import AVFoundation
import Foundation
import CryptoKit
import SwiftUI

@MainActor
final class LabelStore: ObservableObject {
    @Published private(set) var library = WorkspaceLibrary()
    private(set) var libraryRecovered = true
    @Published private(set) var frame: DecodedFrame?
    @Published private(set) var candidate: DecodedFrame?
    @Published private(set) var replacingFrame = false
    @Published private(set) var loading = false
    @Published private(set) var importing = false
    @Published private(set) var completing = false
    @Published private(set) var generating = false
    @Published private(set) var generationIssue: String?
    @Published private(set) var online = false
    @Published var issue: String?
    @Published var frameIssue: String?
    @Published var status: String?
    @Published private(set) var frameStage = "正在读取原帧…"

    private let bili = Bilibili()
    private let directory: URL
    private var stateURL: URL { directory.appending(path: "workspace-v1.json") }
    private var renderTask: Task<Void, Never>?
    private var renderToken = UUID()
    private var relabelOnLoad: String?
    private var acquisitionClipKey: String?
    private var failedSamplingID: UUID?

    var workspace: Workspace? { library.selected.flatMap { library.workspaces[$0] } }
    var request: FrameRequest? { workspace.flatMap { $0.task.frames.indices.contains($0.index) ? $0.task.frames[$0.index] : nil } }
    private var bindingClip: Clip? {
        workspace?.sources.first(where: { $0.key == acquisitionClipKey }) ?? request?.source ?? workspace?.sources.first
    }
    var mark: Mark? {
        guard let request else { return nil }
        return workspace?.task.results?[request.id]
    }
    var local: LocalVideo? { request.flatMap { workspace?.videos[$0.source.key] } }
    var canAttach: Bool {
        bindingClip != nil && !importing && !generating
    }
    var draft: FrameDraft? { request.flatMap { workspace?.drafts?[$0.id] } }
    var hasDraft: Bool { draft != nil }
    var canRestorePrevious: Bool { request.flatMap { workspace?.previousMarks?[$0.id] } != nil }

    init() {
        #if DEBUG
        let evidenceRun = ProcessInfo.processInfo.arguments.contains("--ui-fixture")
        #else
        let evidenceRun = false
        #endif
        directory = URL.applicationSupportDirectory.appending(path: evidenceRun ? "FrameLabeler-UI-Evidence" : "FrameLabeler", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: stateURL.path) {
                let saved = try JSONDecoder().decode(WorkspaceLibrary.self, from: Data(contentsOf: stateURL))
                for (id, workspace) in saved.workspaces {
                    _ = try workspace.validated()
                    guard id == workspace.task.task_id else {
                        throw LabelError("工作记录中的任务或位置无效。")
                    }
                }
                library = saved
            }
        } catch {
            libraryRecovered = false
            issue = "无法恢复本机工作记录。\(error.localizedDescription)"
        }
        #if DEBUG
        if evidenceRun { prepareEvidenceFixture() }
        #endif
        refresh()
    }

    #if DEBUG
    private func prepareEvidenceFixture() {
        guard let source = Bundle.main.url(forResource: "ui-fixture", withExtension: "mp4") else { return }
        do {
            let filename = "ui-fixture.mp4"
            let target = directory.appending(path: filename)
            if !FileManager.default.fileExists(atPath: target.path) { try FileManager.default.copyItem(at: source, to: target) }
            let clip = Clip(bvid: nil, cid: nil, part: 1, local_id: "自制无声验证视频")
            var workspace = Workspace(task: TaskFile(task_id: "ui-evidence", frames: [
                FrameRequest(frame_id: "sample-1", source: clip, time_ms: 500),
                FrameRequest(frame_id: "sample-2", source: clip, time_ms: 1000)
            ]))
            workspace.videos[clip.key] = LocalVideo(filename: filename, displayName: "自制测试图 · 无声.mp4")
            try save(workspace)
        } catch { issue = "验证样例准备失败。\(error.localizedDescription)" }
    }
    #endif

    private func save(_ changed: WorkspaceLibrary) throws {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-save-failure"),
           let id = changed.selected,
           changed.workspaces[id]?.task.results != library.workspaces[id]?.task.results,
           library.workspaces[id] != nil {
            throw LabelError("验证保存失败；输入应保留。")
        }
        #endif
        try JSONEncoder().encode(changed).write(to: stateURL, options: .atomic)
        library = changed
    }

    private func save(_ workspace: Workspace) throws {
        var changed = library
        changed.selected = workspace.task.task_id
        changed.workspaces[workspace.task.task_id] = workspace
        try save(changed)
    }

    func activate(_ task: TaskFile) throws {
        let task = try task.validated()
        if let previous = library.workspaces[task.task_id] {
            guard previous.task.frames == task.frames else {
                throw LabelError("该任务 ID 已对应另一份帧清单。请换一个 task_id。")
            }
            guard task.results?.isEmpty != false || previous.task.results == task.results else {
                throw LabelError("本机已有同名任务。导入不同版本时，请在文件里更换 task_id。")
            }
            try save(previous)
        } else {
            try save(Workspace(task: task))
        }
        online = false
        acquisitionClipKey = nil
        generationIssue = nil
        status = nil
        refresh()
    }

    func switchTo(_ id: String) {
        guard let previous = library.workspaces[id] else { return }
        do {
            try save(previous)
            online = false
            acquisitionClipKey = nil
            generationIssue = nil
            status = nil
            refresh()
        } catch {
            issue = "切换任务失败。\(error.localizedDescription)"
        }
    }

    func importTask(_ url: URL) {
        guard !importing else { return }
        importing = true
        let copy = ImportStorage.beginCopy(url, kind: .task, into: directory)
        Task {
            defer { importing = false }
            do {
                let task = try await Task.detached {
                    let local = try await copy.value
                    return try ImportStorage.readTask(local)
                }.value
                try activate(task)
            } catch {
                issue = "无法导入任务副本。请确认文件已下载到设备、扩展名为 .json 且任务格式正确，再重试。\(error.localizedDescription)"
            }
        }
    }

    private func remoteDirectory(_ id: String) -> URL {
        let key = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: "remote-\(key)", directoryHint: .isDirectory)
    }

    func recordExport(_ task: TaskFile) {
        guard var workspace = library.workspaces[task.task_id] else { return }
        workspace.lastExportedResults = task.results
        workspace.lastExportedFrames = task.frames
        var changed = library
        changed.workspaces[task.task_id] = workspace
        do { try save(changed) }
        catch { issue = "文件已导出，但无法写入本机导出记录。\(error.localizedDescription)" }
    }

    func removeTask(_ id: String) {
        guard !importing, let removed = library.workspaces[id] else { return }
        let wasSelected = library.selected == id
        var changed = library
        let unused = changed.remove(id)
        do { try save(changed) }
        catch {
            issue = "无法删除任务。\(error.localizedDescription)"
            return
        }
        DownloadManager.shared.removeOwner(id)
        if wasSelected {
            online = false
            refresh()
        }
        let legacyCIDs = Set(removed.sources.compactMap(\.cid))
        let remainingFrames = changed.workspaces.values.flatMap { workspace in
            workspace.sources.map { ($0.bvid, $0.cid) }
        }
        let legacyUnused = legacyCIDs.filter { cid in
            !remainingFrames.contains { $0.0 != nil && ($0.1 == nil || $0.1 == cid) }
        }
        let safeLocalFiles = unused.filter {
            let file = URL(fileURLWithPath: $0)
            return $0 == file.lastPathComponent && UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil
        }
        let files = safeLocalFiles.map { directory.appending(path: $0) }
            + legacyUnused.map { directory.appending(path: "video-\($0).mp4") }
            + [remoteDirectory(id)]
        for file in files where FileManager.default.fileExists(atPath: file.path) {
            do { try FileManager.default.removeItem(at: file) }
            catch { issue = "任务已删除，但部分缓存未能清理。\(error.localizedDescription)" }
        }
    }

    func create(link: String, part: Int?, times: [Int64], sampling: FrameSamplingPlan? = nil) async throws {
        importing = true
        defer { importing = false }
        let clip: Clip
        if link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            clip = Clip(bvid: nil, cid: nil, part: part ?? 1, local_id: "本地视频")
        } else {
            clip = try await bili.resolve(link, part: part)
        }
        let frames = times.enumerated().map { index, time in
            FrameRequest(frame_id: "frame-\(index + 1)", source: clip, time_ms: time)
        }
        if let sampling {
            guard sampling.valid else { throw LabelError("请设置有效的取帧间隔。") }
            var workspace = Workspace(task: TaskFile(task_id: UUID().uuidString, frames: []))
            workspace.retainedSources = [clip]
            workspace.pendingSampling = FrameSamplingRequest(clip: clip, plan: sampling)
            try save(workspace.validated())
            acquisitionClipKey = nil
            generationIssue = nil
            refresh()
            if clip.bvid != nil { acquire(clip, in: workspace) }
        } else {
            try activate(TaskFile(task_id: UUID().uuidString, frames: frames))
            if clip.bvid != nil { enableOnline() }
        }
    }

    func attach(_ source: URL) {
        guard !importing, canAttach, let workspace, let clip = bindingClip else { return }
        importing = true
        let copy = ImportStorage.beginCopy(source, kind: .video, into: directory)
        Task {
            defer { importing = false }
            var uncommitted: URL?
            do {
                let target = try await copy.value
                uncommitted = target
                let asset = AVURLAsset(url: target)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let playable = try await asset.load(.isPlayable)
                guard tracks.count == 1, playable else {
                    throw LabelError("副本需要一条系统可读的主视频轨。")
                }
                let replacement = LocalVideo(filename: target.lastPathComponent, displayName: source.lastPathComponent)
                try changeBinding(replacement, taskID: workspace.task.task_id, clipKey: clip.key)
                uncommitted = nil
            } catch {
                if let uncommitted { try? FileManager.default.removeItem(at: uncommitted) }
                issue = "无法导入视频副本。请确认文件已下载到设备、可正常播放且有足够空间，再重试。\(error.localizedDescription)"
            }
        }
    }

    func detach() {
        guard !importing, !generating, let workspace, let clip = bindingClip, workspace.videos[clip.key] != nil else { return }
        do {
            try changeBinding(nil, taskID: workspace.task.task_id, clipKey: clip.key)
        } catch {
            issue = "无法解绑本地视频。\(error.localizedDescription)"
        }
    }

    private func changeBinding(_ video: LocalVideo?, taskID: String, clipKey: String) throws {
        var changed = library
        let unused = try changed.setVideo(video, taskID: taskID, clipKey: clipKey)
        try save(changed)
        // Cancel any older decode and clear its preview before releasing the previous copy.
        online = false
        refresh()
        failedSamplingID = nil
        generateFramesIfReady()
        if let unused {
            let file = URL(fileURLWithPath: unused)
            if unused == file.lastPathComponent,
               UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil {
                do { try FileManager.default.removeItem(at: directory.appending(path: unused)) }
                catch { issue = "绑定已更新，但旧视频副本未能清理。\(error.localizedDescription)" }
            }
        }
    }

    func navigate(to index: Int) {
        guard !importing, var workspace, workspace.task.frames.indices.contains(index) else { return }
        workspace.index = index
        do {
            try save(workspace)
            refresh()
        } catch {
            issue = "无法保存当前位置。\(error.localizedDescription)"
        }
    }

    func selectSource(_ clip: Clip) {
        acquisitionClipKey = clip.key
        if let index = workspace?.task.frames.firstIndex(where: { $0.source.key == clip.key }) { navigate(to: index) }
    }

    func configureSampling(_ plan: FrameSamplingPlan) throws {
        guard !generating, var workspace, workspace.task.frames.isEmpty, let clip = bindingClip, plan.valid else {
            throw LabelError("当前任务不能重新生成帧。")
        }
        workspace.pendingSampling = FrameSamplingRequest(clip: clip, plan: plan)
        try save(workspace.validated())
        failedSamplingID = nil
        generationIssue = nil
        generateFramesIfReady()
    }

    func generateFramesIfReady(retry: Bool = false) {
        guard !generating, let workspace, let pending = workspace.pendingSampling,
              retry || failedSamplingID != pending.id, let url = videoURL(pending.clip, in: workspace) else { return }
        generating = true
        generationIssue = nil
        let taskID = workspace.task.task_id
        Task {
            defer {
                generating = false
                if library.selected != taskID { generateFramesIfReady() }
            }
            do {
                let times = try await FrameSampler.timestamps(url, plan: pending.plan)
                guard let current = library.workspaces[taskID], current.pendingSampling == pending,
                      videoURL(pending.clip, in: current) == url else { return }
                let changedWorkspace = try current.generatingFrames(request: pending, times: times)
                var changedLibrary = library
                changedLibrary.workspaces[taskID] = changedWorkspace
                try save(changedLibrary)
                failedSamplingID = nil
                if library.selected == taskID { refresh(); status = "已自动生成 \(times.count) 帧" }
            } catch {
                failedSamplingID = pending.id
                if library.selected == taskID { generationIssue = "未改动已有标注。" + error.localizedDescription }
            }
        }
    }

    @discardableResult func removeFrame(id: String) -> Bool {
        guard !importing, !completing, !generating, let workspace else { return false }
        do {
            try save(workspace.removingFrame(id: id))
            relabelOnLoad = nil
            refresh()
            status = "已删除本帧，可撤销"
            return true
        } catch { issue = "删除未保存，原帧和标注仍保留。" + error.localizedDescription; return false }
    }

    func undoRemoveFrame() {
        guard !importing, !completing, !generating, let workspace else { return }
        do {
            try save(workspace.restoringRemovedFrame())
            refresh()
            status = "已恢复删除的帧及标注"
        } catch { issue = error.localizedDescription }
    }

    func openFrame(_ index: Int, relabel: Bool = false) {
        guard let workspace, workspace.task.frames.indices.contains(index) else { return }
        relabelOnLoad = relabel ? workspace.task.frames[index].id : nil
        navigate(to: index)
    }

    func enableOnline() {
        online = true
        guard let request, let workspace else { return }
        acquire(request.source, in: workspace)
    }

    func acquire(_ clip: Clip, in workspace: Workspace) {
        var checked = clip
        checked.cid = expectedCID(clip, in: workspace)
        DownloadManager.shared.start(clip: checked, taskID: workspace.task.task_id)
    }

    private func expectedCID(_ clip: Clip, in workspace: Workspace) -> Int64? {
        clip.cid ?? workspace.task.frames.lazy.filter { $0.source.key == clip.key }
            .compactMap { $0.source.cid ?? workspace.task.results?[$0.id]?.cid }.first
    }

    func videoURL(_ clip: Clip, in workspace: Workspace) -> URL? {
        if let local = workspace.videos[clip.key] { return directory.appending(path: local.filename) }
        let cid = expectedCID(clip, in: workspace)
        if let cached = DownloadManager.shared.file(for: clip, expectedCID: cid) { return cached }
        // Unverified legacy network files stay on disk but cannot satisfy a new
        // 720p acquisition. Existing labels remain available for export/restoration.
        return nil
    }

    var editingLabels: Labels? { draft?.labels ?? (replacingFrame ? nil : mark?.labels) }

    func confirmCandidate() {
        guard let candidate else { return }
        replacingFrame = mark?.evidence.map { !sameFrame(candidate.evidence, $0) } ?? false
        frame = candidate
        self.candidate = nil
        frameIssue = nil
        if replacingFrame { beginRelabel(clear: true) }
    }

    private func sameFrame(_ current: Evidence, _ previous: Evidence) -> Bool {
        let original = CMTime(value: previous.value, timescale: previous.timescale)
        let actual = CMTime(value: current.value, timescale: current.timescale)
        return CMTimeCompare(original, actual) == 0 && previous.matchesPixelsAndSize(current)
    }

    func refresh(previewAt: Int64? = nil) {
        renderTask?.cancel()
        renderToken = UUID()
        let token = renderToken
        frame = nil
        candidate = nil
        replacingFrame = false
        frameIssue = nil
        status = nil
        loading = false
        guard let request, let workspace else { return }
        let video = local
        let expectedCID = expectedCID(request.source, in: workspace)
        guard let path = videoURL(request.source, in: workspace) else { return }

        loading = true
        frameStage = video == nil ? "正在查询 B站分 P…" : "正在解码原帧…"
        renderTask = Task {
            defer { if token == renderToken { loading = false } }
            do {
                let cid = expectedCID ?? DownloadManager.shared.job(for: request.source)?.cid
                frameStage = "正在解码原帧…"
                let saved = draft?.evidence ?? mark?.evidence
                let decoded = try await FrameDecoder.decode(path, at: request.time_ms, cid: cid,
                                                            videoOnly: video == nil, previewAt: previewAt,
                                                            restore: previewAt == nil ? saved : nil)
                guard token == renderToken, !Task.isCancelled else { return }
                if previewAt != nil {
                    candidate = decoded
                    return
                }
                if let saved, !sameFrame(decoded.evidence, saved) {
                    frameIssue = "实际帧与已标注的时间、画幅或像素不同。请核对片源或查看人工预览。"
                    return
                }
                frame = decoded
                if relabelOnLoad == request.id {
                    relabelOnLoad = nil
                    beginRelabel()
                }
            } catch {
                guard token == renderToken, !Task.isCancelled else { return }
                frameIssue = "取帧失败。\(error.localizedDescription)"
            }
        }
    }

    func update(_ edit: (inout Labels) -> Void) {
        guard let frame, let request, var workspace, !importing else { return }
        do {
            try workspace.editFrame(request, evidence: frame.evidence, cid: frame.cid ?? request.source.cid, edit: edit)
            try save(workspace)
            status = "草稿已保存"
        } catch {
            // Keep the latest input in memory even when the atomic disk write fails.
            // Done will retry this draft and must not save an older field value.
            var retained = library
            retained.workspaces[workspace.task.task_id] = workspace
            library = retained
            issue = "草稿未写入磁盘，输入仍保留。请检查存储空间后重试。\(error.localizedDescription)"
        }
    }

    func saveSheet(_ labels: Labels, baseline: Labels, expectedID: String,
                   evidence: Evidence, advance: Bool) throws -> FrameCompletion {
        guard !completing, !importing, !loading, let frame, let request, let workspace,
              request.id == expectedID, frame.evidence.sameIdentity(as: evidence) else {
            throw LabelError("当前截图已变化，未覆盖原标注。")
        }
        completing = true
        defer { completing = false }
        let (changed, outcome) = try workspace.applyingSheet(labels, baseline: baseline, expectedID: expectedID,
            evidence: evidence, cid: frame.cid ?? request.source.cid, advance: advance)
        try save(changed)
        status = advance ? "已保存标注" : "草稿已保存"
        if advance { replacingFrame = false }
        if outcome == .next { refresh() }
        return outcome
    }

    func beginRelabel(clear: Bool = false) {
        guard let frame, let request, var workspace, !importing else { return }
        do {
            if replacingFrame { workspace.drafts?[request.id] = nil }
            try workspace.editFrame(request, evidence: frame.evidence, cid: frame.cid ?? request.source.cid,
                                    relabel: true, clear: clear)
            try save(workspace)
            status = clear ? "已清空本帧草稿，可撤销" : "正在重标 · 旧记录保留至保存成功"
        } catch { issue = error.localizedDescription }
    }

    @discardableResult func completeFrame() -> Bool {
        guard let id = request?.id else { return false }
        return finishFrame(expectedID: id, advance: false) != nil
    }

    func finishFrame(expectedID: String, advance: Bool = true) -> FrameCompletion? {
        guard !completing, !importing, !loading, let frame, let request,
              request.id == expectedID, let workspace else { return nil }
        completing = true
        defer { completing = false }
        do {
            let (changed, outcome) = try workspace.completingFrame(expectedID: expectedID,
                evidence: frame.evidence, cid: frame.cid ?? request.source.cid, advance: advance)
            // Save both the mark and next index together. A failed write changes neither.
            try save(changed)
            replacingFrame = false
            if outcome == .next { refresh() }
            status = "已保存标注"
            return outcome
        } catch {
            issue = "标注未保存，仍停留在本帧，输入和旧记录保留。\(error.localizedDescription)"
            return nil
        }
    }

    func restoreDraft(undoClear: Bool = false) {
        guard let request, var workspace else { return }
        if undoClear, let labels = workspace.drafts?[request.id]?.clearedLabels {
            workspace.drafts?[request.id]?.labels = labels
            workspace.drafts?[request.id]?.clearedLabels = nil
        } else { workspace.drafts?[request.id] = nil }
        do { try save(workspace); refresh() }
        catch { issue = "恢复未保存。\(error.localizedDescription)" }
    }

    func restorePrevious() {
        guard let request, var workspace, let previous = workspace.previousMarks?[request.id] else { return }
        workspace.previousMarks?[request.id] = workspace.task.results?[request.id]
        workspace.task.results?[request.id] = previous
        workspace.drafts?[request.id] = nil
        do { try save(workspace); refresh() }
        catch { issue = "恢复未保存。\(error.localizedDescription)" }
    }

    func skip() {
        writeMark(Mark(disposition: "skipped", cid: frame?.cid ?? mark?.cid ?? request?.source.cid,
                       evidence: frame?.evidence ?? mark?.evidence, labels: nil))
    }

    private func writeMark(_ mark: Mark) {
        guard var workspace, let request, !importing else { return }
        var results = workspace.task.results ?? [:]
        if let previous = results[request.id] {
            if workspace.previousMarks == nil { workspace.previousMarks = [:] }
            workspace.previousMarks?[request.id] = previous
        }
        results[request.id] = mark
        workspace.drafts?[request.id] = nil
        workspace.task.results = results
        workspace.task.schema_version = max(workspace.task.schema_version, mark.labels?.requiredSchema ?? 1)
        if mark.evidence?.selection != nil { workspace.task.schema_version = 5 }
        do {
            try save(workspace)
            replacingFrame = false
            status = mark.disposition == "skipped" ? "已保存跳过" : "已自动保存"
        } catch {
            issue = "标注未保存。\(error.localizedDescription)"
        }
    }
}
