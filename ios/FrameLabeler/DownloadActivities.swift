import ActivityKit
import Foundation

@MainActor
final class DownloadActivities {
    private var pending: ([VideoDownload], Bool)?
    private var running = false
    private var requested: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "download-activity-requests-v1") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "download-activity-requests-v1") }
    }
    func allowAgain(_ id: UUID) { requested.remove(id.uuidString) }
    func reconcile(_ jobs: [VideoDownload], mayStart: Bool) {
        pending = (jobs, mayStart)
        guard !running else { return }
        running = true
        Task {
            defer { running = false }
            while let (jobs, mayStart) = pending {
                pending = nil
                await synchronize(jobs, mayStart: mayStart)
            }
        }
    }
    private func content(_ job: VideoDownload) -> ActivityContent<DownloadActivityAttributes.ContentState> {
        ActivityContent(state: .init(phase: job.phase.title, received: job.received,
                                     expected: job.expected, updated: job.updated),
                        staleDate: job.phase.active ? Date().addingTimeInterval(90) : nil)
    }
    private func synchronize(_ jobs: [VideoDownload], mayStart: Bool) async {
        let byID = Dictionary(uniqueKeysWithValues: jobs.map { ($0.id, $0) })
        var retained = Set<UUID>()
        for activity in Activity<DownloadActivityAttributes>.activities {
            let id = activity.attributes.downloadID
            guard let job = byID[id], !job.taskIDs.isEmpty, retained.insert(id).inserted else {
                await activity.end(nil, dismissalPolicy: .immediate)
                continue
            }
            if job.phase.active {
                await activity.update(content(job))
            } else {
                await activity.end(content(job), dismissalPolicy: .after(Date().addingTimeInterval(30)))
            }
        }
        guard mayStart, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        for job in jobs where job.phase.active && !job.taskIDs.isEmpty && !retained.contains(job.id) {
            guard !requested.contains(job.id.uuidString) else { continue }
            // Remember requests even if denied/dismissed: no repeat prompt on every byte update.
            requested.insert(job.id.uuidString)
            do {
                _ = try Activity.request(attributes: DownloadActivityAttributes(downloadID: job.id, part: job.clip.part),
                                         content: content(job), pushType: nil)
            } catch {
                // ActivityKit is optional presentation. Its failure cannot fail a transfer.
            }
        }
    }
}
