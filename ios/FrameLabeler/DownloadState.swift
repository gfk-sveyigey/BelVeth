import Foundation

enum DownloadPhase: String, Codable {
    case resolving, downloading, verifying, ready, failed, cancelled
    var active: Bool { [.resolving, .downloading, .verifying].contains(self) }
    var title: String {
        switch self {
        case .resolving: "解析片源"
        case .downloading: "下载视频"
        case .verifying: "处理并校验"
        case .ready: "获取完成"
        case .failed: "获取失败"
        case .cancelled: "已取消"
        }
    }
}

struct VideoDownload: Codable, Equatable, Identifiable {
    var id = UUID()
    var clip: Clip
    var taskIDs: Set<String>
    var phase = DownloadPhase.resolving
    var received: Int64 = 0
    var expected: Int64?
    var cid: Int64?
    var attempt: UUID?
    var sessionTaskID: Int?
    var canonicalURL: URL?
    var candidates = [URL]()
    var nextCandidate = 0
    var refreshCount = 0
    var hasPublished = false
    var issue: String?
    var filename: String?
    var previousFilenames: [String]?
    var verifiedDimensions: VideoDimensions?
    var verifiedQualityPolicy: Int?
    var candidateQualityPolicy: Int?
    var meetsVideoQuality: Bool {
        BilibiliVideoQuality.reusable(dimensions: verifiedDimensions, policy: verifiedQualityPolicy)
    }
    var updated = Date()
    var fraction: Double? {
        guard let expected, expected > 0 else { return nil }
        return min(1, max(0, Double(received) / Double(expected)))
    }
    var byteText: String {
        let downloaded = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
        guard let expected, expected > 0 else { return "已下载 \(downloaded) · 总量未知" }
        return "\(downloaded) / \(ByteCountFormatter.string(fromByteCount: expected, countStyle: .file))"
    }
    mutating func progress(attempt: UUID, received: Int64, expected: Int64) {
        guard self.attempt == attempt, phase == .downloading else { return }
        self.received = max(0, received)
        self.expected = expected > 0 ? expected : nil
        updated = Date()
    }
    mutating func finish(_ phase: DownloadPhase, issue: String? = nil) {
        self.phase = phase
        self.issue = issue
        updated = Date()
        if !phase.active { sessionTaskID = nil }
    }
    func accepts(_ attempt: UUID) -> Bool { self.attempt == attempt && phase.active }
}

struct DownloadLedger: Codable {
    var jobs = [UUID: VideoDownload]()
    mutating func acquire(clip: Clip, taskID: String) -> UUID {
        // The transfer belongs to a video/part, not a frame or selected screen.
        if let id = jobs.values.first(where: { $0.clip.key == clip.key })?.id {
            jobs[id]?.taskIDs.insert(taskID)
            return id
        }
        let job = VideoDownload(clip: clip, taskIDs: [taskID])
        jobs[job.id] = job
        return job.id
    }
    mutating func reconcile(liveAttempts: Set<UUID>, stagedAttempts: Set<UUID>) {
        for id in jobs.keys {
            guard let job = jobs[id], job.phase.active else { continue }
            if let attempt = job.attempt, stagedAttempts.contains(attempt) {
                jobs[id]?.phase = .verifying
            } else if [.downloading, .verifying].contains(job.phase),
                      job.attempt.map({ !liveAttempts.contains($0) }) ?? true {
                jobs[id]?.finish(.failed, issue: "系统传输已结束或被移除。点重试重新获取；已有标注不受影响。")
            }
        }
    }
}

// Pure reconciliation decisions shared by the ActivityKit adapter and recovery checks.
enum DownloadActivityPolicy {
    enum ExistingAction { case update, finish, remove }
    static func action(for job: VideoDownload?, duplicate: Bool) -> ExistingAction {
        guard let job, !job.taskIDs.isEmpty, !duplicate else { return .remove }
        return job.phase.active ? .update : .finish
    }
    static func mayRequest(_ job: VideoDownload, retained: Bool, alreadyRequested: Bool,
                           foreground: Bool, enabled: Bool) -> Bool {
        foreground && enabled && job.phase.active && !job.taskIDs.isEmpty && !retained && !alreadyRequested
    }
}

// Background sessions follow redirects themselves. Only a preflighted direct URL may
// be scheduled; a changed final URL (or an observed redirect) is never accepted as media.
enum BackgroundMediaBoundary {
    static func accepts(canonical: URL, final: URL?, redirects: Int?) -> Bool {
        BilibiliHosts.secure(canonical) && canonical.fragment == nil &&
        canonical.host.map(PublicMediaHost.eligibleName) == true && final == canonical &&
        (redirects ?? 0) == 0
    }
}
