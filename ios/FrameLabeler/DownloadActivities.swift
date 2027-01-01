import ActivityKit
import Foundation
import UIKit

@MainActor
final class DownloadActivities {
    private var pending: ([VideoDownload], Bool)?
    private var running = false
    private var waiters = [CheckedContinuation<Void, Never>]()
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
            defer {
                running = false
                let finished = waiters; waiters = []
                for waiter in finished { waiter.resume() }
            }
            while let (jobs, mayStart) = pending {
                pending = nil
                await synchronize(jobs, mayStart: mayStart)
            }
        }
    }
    func flush() async {
        guard running else { return }
        await withCheckedContinuation { waiters.append($0) }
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
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--ui-fixture") {
                if id != Self.evidenceID { continue }
                if ProcessInfo.processInfo.arguments.contains("--ui-activity-sample") { continue }
            }
            #endif
            let duplicate = !retained.insert(id).inserted
            switch DownloadActivityPolicy.action(for: byID[id], duplicate: duplicate) {
            case .remove:
                await activity.end(nil, dismissalPolicy: .immediate)
            case .update:
                if let job = byID[id] { await activity.update(content(job)) }
            case .finish:
                if let job = byID[id] { await activity.end(content(job), dismissalPolicy: .after(Date().addingTimeInterval(30))) }
            }
        }
        let enabled = ActivityAuthorizationInfo().areActivitiesEnabled
        for job in jobs {
            guard DownloadActivityPolicy.mayRequest(job, retained: retained.contains(job.id),
                alreadyRequested: requested.contains(job.id.uuidString), foreground: mayStart, enabled: enabled) else { continue }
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
    #if DEBUG
    private static let evidenceID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    static func showEvidenceSample() async -> String {
        // Explicitly marked display data; this checks the actual WidgetKit/ActivityKit
        // rendering on Simulator and is never used as evidence of a network transfer.
        let id = evidenceID
        for existing in Activity<DownloadActivityAttributes>.activities where existing.attributes.downloadID == id {
            await existing.end(nil, dismissalPolicy: .immediate)
        }
        do {
            for _ in 0..<20 {
                if UIApplication.shared.applicationState == .active { break }
                try? await Task.sleep(for: .milliseconds(200))
            }
            let state = DownloadActivityAttributes.ContentState(phase: "展示样例", received: 25_000_000,
                                                                 expected: 100_000_000, updated: Date())
            let activity = try Activity.request(attributes: DownloadActivityAttributes(downloadID: id, part: 1),
                                                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(15)), pushType: nil)
            Task {
                try? await Task.sleep(for: .seconds(60))
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            return "ActivityKit 展示样例已请求：\(activity.activityState)"
        } catch { return "ActivityKit 展示样例不可用：\(error.localizedDescription)" }
    }
    #endif
}
