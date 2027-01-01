import AVFoundation
import Foundation
import UIKit

@MainActor
final class DownloadManager: ObservableObject {
    static let shared: DownloadManager = {
        #if DEBUG
        let root = ProcessInfo.processInfo.arguments.contains("--ui-fixture") ? "FrameLabeler-UI-Evidence" : "FrameLabeler"
        #else
        let root = "FrameLabeler"
        #endif
        return DownloadManager(directory: URL.applicationSupportDirectory.appending(path: root + "/Downloads"))
    }()
    @Published private(set) var ledger = DownloadLedger()
    @Published var issue: String?
    private let directory: URL
    private let bili = Bilibili()
    private let activities = DownloadActivities()
    private var work = [UUID: Task<Void, Never>]()
    private var workTokens = [UUID: UUID]()
    private var recovering = false
    private var lastProgressSave = Date.distantPast
    private var lastActivityUpdate = Date.distantPast
    private lazy var transport = BackgroundTransport(directory: directory.appending(path: "incoming"), onEvent: { [weak self] event in
        self?.receive(event)
    }, onFinished: { [weak self] completion in
        guard let self else { completion(); return }
        self.finishBackgroundBatch(completion)
    })
    private var ledgerURL: URL { directory.appending(path: "downloads-v1.json") }

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "FrameLabeler/Downloads")) {
        self.directory = directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            if FileManager.default.fileExists(atPath: ledgerURL.path) {
                ledger = try JSONDecoder().decode(DownloadLedger.self, from: Data(contentsOf: ledgerURL))
            }
        } catch { issue = "无法恢复下载记录。\(error.localizedDescription)" }
    }

    private func persist(_ replacement: DownloadLedger) throws {
        try JSONEncoder().encode(replacement).write(to: ledgerURL, options: .atomic)
        ledger = replacement
    }
    @discardableResult private func change(_ id: UUID, _ edit: (inout VideoDownload) -> Void) -> Bool {
        guard var job = ledger.jobs[id] else { return false }
        edit(&job)
        job.updated = Date()
        var changed = ledger
        changed.jobs[id] = job
        do { try persist(changed); updateActivities(); return true }
        catch { issue = "下载状态未能保存。请检查可用空间后重试。"; return false }
    }
    func job(for clip: Clip) -> VideoDownload? { ledger.jobs.values.first { $0.clip.key == clip.key } }
    func file(for clip: Clip, expectedCID: Int64?) -> URL? {
        guard let job = job(for: clip), job.phase == .ready, job.meetsVideoQuality,
              expectedCID == nil || expectedCID == job.cid, let filename = job.filename,
              filename == URL(fileURLWithPath: filename).lastPathComponent else { return nil }
        let url = directory.appending(path: filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    func start(clip: Clip, taskID: String) {
        guard clip.bvid != nil else { return }
        if let existing = job(for: clip), let cid = existing.cid, let expected = clip.cid, cid != expected {
            issue = "此分 P 已关联不同 CID，未复用或覆盖视频。请核对任务片源。"
            return
        }
        var changed = ledger
        let id = changed.acquire(clip: clip, taskID: taskID)
        do { try persist(changed) } catch { issue = "无法建立下载记录。"; return }
        if let job = ledger.jobs[id], job.phase.active, job.attempt != nil || work[id] != nil { return }
        if file(for: clip, expectedCID: clip.cid) != nil { return }
        retry(id)
    }
    func retry(_ id: UUID) {
        guard ledger.jobs[id] != nil else { return }
        work[id]?.cancel()
        work[id] = nil; workTokens[id] = nil
        let old = ledger.jobs[id]?.attempt
        guard change(id, { job in
            job.phase = .resolving; job.issue = nil; job.attempt = nil; job.sessionTaskID = nil
            job.received = 0; job.expected = nil; job.candidates = []; job.nextCandidate = 0; job.refreshCount = 0
            job.hasPublished = false; job.candidateQualityPolicy = nil
        }) else { return }
        if let old {
            Task { for task in await transport.allTasks() where task.taskDescription == old.uuidString { task.cancel() } }
            transport.discard(old)
        }
        activities.allowAgain(id)
        updateActivities()
        scheduleNext(id)
    }
    func cancel(_ id: UUID) {
        guard let job = ledger.jobs[id], job.phase.active else { return }
        guard change(id, { $0.finish(.cancelled) }) else { return }
        work[id]?.cancel(); work[id] = nil
        if let attempt = job.attempt {
            Task { for task in await transport.allTasks() where task.taskDescription == attempt.uuidString { task.cancel() } }
            transport.discard(attempt)
        }
    }
    func removeOwner(_ taskID: String) {
        for job in ledger.jobs.values where job.taskIDs.contains(taskID) {
            if job.taskIDs.count == 1 { removeUnused(job) }
            else { _ = change(job.id) { $0.taskIDs.remove(taskID) } }
        }
    }
    func syncOwners(_ library: WorkspaceLibrary) {
        for job in ledger.jobs.values {
            let owners = Set(library.workspaces.values.filter { workspace in
                workspace.task.frames.contains { $0.source.key == job.clip.key }
            }.map { $0.task.task_id })
            if owners.isEmpty { removeUnused(job) }
            else if owners != job.taskIDs { _ = change(job.id) { $0.taskIDs = owners } }
        }
    }
    private func removeUnused(_ job: VideoDownload) {
        cancel(job.id)
        var changed = ledger
        changed.jobs[job.id] = nil
        do { try persist(changed) }
        catch { issue = "未使用的视频记录未能清理。"; return }
        if let attempt = job.attempt { transport.discard(attempt) }
        for filename in ([job.filename].compactMap { $0 } + (job.previousFilenames ?? [])) {
            guard filename == URL(fileURLWithPath: filename).lastPathComponent,
                  filename.hasPrefix(job.id.uuidString), filename.hasSuffix(".mp4"),
                  FileManager.default.fileExists(atPath: directory.appending(path: filename).path) else { continue }
            do { try FileManager.default.removeItem(at: directory.appending(path: filename)) }
            catch { issue = "任务已删除，专用视频缓存未能清理。" }
        }
        updateActivities()
    }
    func connectBackground(completion: @escaping () -> Void) {
        transport.finishBackgroundEvents(completion)
        recover()
    }
    func recover() {
        transport.reconnect()
        guard !recovering else { return }
        recovering = true
        Task {
            defer { recovering = false }
            // Old candidates never acquire the new quality policy by decoding defaults.
            // Preserve completed video files while restarting unqualified active work.
            for job in ledger.jobs.values where job.phase.active && job.candidateQualityPolicy != BilibiliVideoQuality.policyVersion {
                retry(job.id)
            }
            let snapshot = ledger
            let tasks = await transport.allTasks()
            let live = Set(tasks.compactMap { $0.taskDescription.flatMap(UUID.init(uuidString:)) })
            let staged = Set(ledger.jobs.values.compactMap { job -> UUID? in
                guard let id = job.attempt, FileManager.default.fileExists(atPath: transport.stagedURL(id).path) else { return nil }
                return id
            })
            var recovered = snapshot
            recovered.reconcile(liveAttempts: live, stagedAttempts: staged)
            var changed = ledger
            for (id, job) in snapshot.jobs where work[id] == nil && ledger.jobs[id]?.attempt == job.attempt && ledger.jobs[id]?.phase == job.phase {
                changed.jobs[id] = recovered.jobs[id]
            }
            do { try persist(changed) } catch { issue = "下载恢复状态未能保存。"; return }
            for task in tasks {
                guard let attempt = task.taskDescription.flatMap(UUID.init(uuidString:)),
                      ledger.jobs.values.contains(where: { $0.accepts(attempt) }) else { task.cancel(); continue }
                if task.state == .suspended { task.resume() }
                if let id = ledger.jobs.values.first(where: { $0.attempt == attempt })?.id {
                    _ = change(id) { $0.progress(attempt: attempt, received: task.countOfBytesReceived,
                                               expected: task.countOfBytesExpectedToReceive) }
                }
            }
            for job in ledger.jobs.values where job.phase.active {
                if let attempt = job.attempt, staged.contains(attempt), !live.contains(attempt), let receipt = transport.receipt(attempt) {
                    handleReceipt(job.id, receipt: receipt)
                } else if job.phase == .resolving, work[job.id] == nil { scheduleNext(job.id) }
            }
            updateActivities()
        }
    }
    private func scheduleNext(_ id: UUID) {
        guard work[id] == nil, ledger.jobs[id]?.phase.active == true else { return }
        let token = UUID()
        workTokens[id] = token
        work[id] = Task {
            defer { if workTokens[id] == token { work[id] = nil; workTokens[id] = nil } }
            do {
                guard let initial = ledger.jobs[id], let bvid = initial.clip.bvid else { return }
                let cid = try await bili.cid(bvid: bvid, part: initial.clip.part)
                try Task.checkCancellation()
                guard initial.clip.cid == nil || initial.clip.cid == cid,
                      initial.cid == nil || initial.cid == cid else { throw LabelError("片源 CID 已改变，请核对分 P。") }
                guard change(id, { $0.cid = cid }) else { return }
                while let job = ledger.jobs[id], job.phase.active {
                    try Task.checkCancellation()
                    if job.candidateQualityPolicy != BilibiliVideoQuality.policyVersion || job.nextCandidate >= job.candidates.count {
                        if job.hasPublished {
                            guard job.refreshCount < 1 else { throw LabelError(job.issue ?? "候选视频轨均不可用。请重试或绑定本地视频。") }
                            guard change(id, { $0.refreshCount += 1 }) else { return }
                        }
                        let urls = try await bili.publishedVideoURLs(bvid: bvid, cid: cid)
                        try Task.checkCancellation()
                        guard change(id, { $0.candidates = urls; $0.nextCandidate = 0; $0.hasPublished = true; $0.candidateQualityPolicy = BilibiliVideoQuality.policyVersion }) else { return }
                    }
                    guard let next = ledger.jobs[id], next.nextCandidate < next.candidates.count else { continue }
                    let candidate = next.candidates[next.nextCandidate]
                    guard change(id, { $0.nextCandidate += 1 }) else { return }
                    do {
                        let (request, expected) = try await bili.prepareBackground(candidate, bvid: bvid)
                        try Task.checkCancellation()
                        let attempt = UUID()
                        let task = transport.task(request: request, attempt: attempt)
                        // Persist linkage before resume: recovery may safely resume a suspended task.
                        guard change(id, { job in
                            job.attempt = attempt; job.canonicalURL = request.url
                            job.sessionTaskID = task.taskIdentifier; job.phase = .downloading
                            job.received = 0; job.expected = expected; job.issue = nil
                        }) else { task.cancel(); return }
                        task.resume()
                        return
                    } catch MediaCandidateFailure.retry(let message) {
                        guard change(id, { $0.issue = message }) else { return }
                    }
                }
            } catch {
                guard !Task.isCancelled, ledger.jobs[id]?.phase.active == true else { return }
                _ = change(id) { $0.finish(.failed, issue: error.localizedDescription) }
            }
        }
    }
    private func receive(_ event: TransferEvent) {
        let attempt: UUID
        switch event {
        case .progress(let id, _, _), .staged(let id), .completed(let id, _), .waiting(let id): attempt = id
        }
        guard let id = ledger.jobs.values.first(where: { $0.accepts(attempt) })?.id else {
            if case .completed = event { transport.discard(attempt) }
            return
        }
        switch event {
        case .progress(_, let received, let expected):
            ledger.jobs[id]?.progress(attempt: attempt, received: received, expected: expected)
            if Date().timeIntervalSince(lastProgressSave) >= 1 {
                lastProgressSave = Date()
                do { try persist(ledger) } catch { issue = "下载进度记录未能保存。" }
            }
            if Date().timeIntervalSince(lastActivityUpdate) >= 2 { lastActivityUpdate = Date(); updateActivities() }
        case .staged:
            _ = change(id) { $0.phase = .verifying }
        case .waiting:
            _ = change(id) { $0.issue = "等待网络连接，系统会继续传输。" }
        case .completed(_, let receipt):
            handleReceipt(id, receipt: receipt)
        }
    }
    private func handleReceipt(_ id: UUID, receipt: TransferReceipt) {
        if let code = receipt.errorCode {
            let retryable = code != URLError.cancelled.rawValue &&
                !Bilibili.isTLSFailure(URLError(URLError.Code(rawValue: code))) && code != NSFileWriteUnknownError
            failAttempt(id, attempt: receipt.attempt, message: "系统下载失败（代码 \(code)）。请检查网络和存储空间。", retryable: retryable)
        } else { verify(id, receipt: receipt) }
    }
    private func failAttempt(_ id: UUID, attempt: UUID, message: String, retryable: Bool) {
        work[id]?.cancel()
        work[id] = nil; workTokens[id] = nil
        transport.discard(attempt)
        guard change(id, { job in
            job.attempt = nil; job.sessionTaskID = nil
            job.finish(retryable ? .resolving : .failed, issue: message)
        }) else { return }
        if retryable { scheduleNext(id) }
    }
    private func verify(_ id: UUID, receipt: TransferReceipt) {
        guard work[id] == nil, let job = ledger.jobs[id], job.accepts(receipt.attempt) else { return }
        _ = change(id) { $0.phase = .verifying }
        let token = UUID()
        workTokens[id] = token
        work[id] = Task {
            defer { if workTokens[id] == token { work[id] = nil; workTokens[id] = nil } }
            do {
                guard let canonical = job.canonicalURL,
                      BackgroundMediaBoundary.accepts(canonical: canonical, final: receipt.finalURL, redirects: receipt.redirects) else {
                    throw MediaCandidateFailure.retry("系统下载地址与预检直达地址不一致，已拒收并尝试备用轨。")
                }
                guard receipt.status == 200 else {
                    if receipt.status == 404 || (500...599).contains(receipt.status) {
                        throw MediaCandidateFailure.retry("视频下载 HTTP \(receipt.status)。")
                    }
                    throw LabelError("视频下载 HTTP \(receipt.status)，请核对公开访问权限。")
                }
                guard ["video/mp4", "application/mp4", "application/octet-stream"].contains(receipt.mime ?? "") else {
                    throw LabelError("服务器未返回 MP4 视频轨。")
                }
                let dns = await Task.detached { PublicMediaHost.resolve(canonical.host ?? "") }.value
                guard dns.usable else { throw MediaCandidateFailure.retry("下载后地址复核：\(dns.description)") }
                let staged = transport.stagedURL(receipt.attempt)
                let extracted = staged.appendingPathExtension("video.mp4")
                // A durable incoming file/receipt allows extraction to start again
                // after a system interruption. Never reuse an unfinished export.
                try? FileManager.default.removeItem(at: extracted)
                defer { try? FileManager.default.removeItem(at: extracted) }
                let prepared: (url: URL, dimensions: VideoDimensions)
                do { prepared = try await RemoteVideoValidation.prepare(at: staged, videoOnly: extracted) }
                catch { throw MediaCandidateFailure.retry(error.localizedDescription) }
                try Task.checkCancellation()
                guard ledger.jobs[id]?.accepts(receipt.attempt) == true else { return }
                let filename = job.id.uuidString + "-" + UUID().uuidString + ".mp4"
                let final = directory.appending(path: filename)
                // Keep the durable incoming file until the ledger is committed.
                if prepared.url == staged { try FileManager.default.copyItem(at: staged, to: final) }
                else { try FileManager.default.moveItem(at: prepared.url, to: final) }
                let bytes = (try final.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
                guard change(id, { job in
                    if let previous = job.filename, previous != filename {
                        job.previousFilenames = (job.previousFilenames ?? []) + [previous]
                    }
                    job.verifiedDimensions = prepared.dimensions
                    job.verifiedQualityPolicy = BilibiliVideoQuality.policyVersion
                    job.filename = filename; job.received = Int64(bytes); job.expected = Int64(bytes)
                    job.finish(.ready)
                }) else {
                    // Only remove this unpublished new copy, never the retained video.
                    try? FileManager.default.removeItem(at: final)
                    return
                }
                transport.discard(receipt.attempt)
            } catch MediaCandidateFailure.retry(let message) {
                guard !Task.isCancelled, ledger.jobs[id]?.accepts(receipt.attempt) == true else { return }
                work[id] = nil
                failAttempt(id, attempt: receipt.attempt, message: message, retryable: true)
            } catch {
                guard !Task.isCancelled, ledger.jobs[id]?.accepts(receipt.attempt) == true else { return }
                failAttempt(id, attempt: receipt.attempt, message: error.localizedDescription, retryable: false)
            }
        }
    }
    private func updateActivities() {
        activities.reconcile(Array(ledger.jobs.values), mayStart: UIApplication.shared.applicationState == .active)
    }
    private func finishBackgroundBatch(_ completion: @escaping () -> Void) {
        // Files/receipts are already durable. Finish current local verification and
        // ActivityKit updates before releasing the system's background event window.
        Task {
            let validators = work.filter { ledger.jobs[$0.key]?.phase == .verifying }.map(\.value)
            for validator in validators { await validator.value }
            await activities.flush()
            completion()
        }
    }
}
