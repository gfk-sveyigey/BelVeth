import Foundation

enum VerifyFrameSelection {
    static func run() throws {
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw LabelError(message) } }
        let plan = FrameSamplingPlan()
        let times: [Int64] = [503, 537, 503, 603, 1536, 1510, 2501, 2600, 3505]
        try require(try plan.selecting(times) == [503, 1510, 2600, 3505], "Interval sampling drifted or invented times absent from the source.")
        let every = FrameSamplingPlan(mode: .everyFrame)
        try require(try every.selecting(times) == Array(Set(times)).sorted(), "Per-frame sampling lost or repeated presentation times.")
        try require((try? FrameSamplingPlan(interval_ms: 0).selecting(times)) == nil &&
                    (try? plan.selecting([-1, 0])) == nil && (try? plan.selecting([])) == nil, "Invalid sampling input was accepted.")
        try require((try? every.selecting(Array(Int64(0)...100_000))) == nil, "Oversized generated task was silently truncated.")
        let clip = Clip(bvid: nil, cid: nil, part: 1, local_id: "sampling-source")
        let sampling = FrameSamplingRequest(clip: clip, plan: plan)
        var pending = Workspace(task: TaskFile(task_id: "auto", frames: []))
        pending.retainedSources = [clip]; pending.pendingSampling = sampling
        pending = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(pending)).validated()
        try require(pending.pendingSampling == sampling && pending.sources == [clip] && (try? pending.task.validated()) == nil,
                    "An empty pending local task lost its source, or leaked into the nonempty export contract.")
        let generated = try pending.generatingFrames(request: sampling, times: times)
        try require(generated.task.frames.map(\.time_ms) == [503, 1510, 2600, 3505] && generated.pendingSampling == nil &&
                    Set(generated.task.frames.map(\.id)).count == 4, "Generation failed to create stable unique requests.")
        try require((try? generated.generatingFrames(request: sampling, times: times)) == nil, "Late generation overwrote an existing task.")

        let frames = (0..<3).map { FrameRequest(frame_id: "delete-\($0)", source: clip, time_ms: Int64($0 * 1000)) }
        let evidence = Evidence(value: 1000, timescale: 1000, width: 1280, height: 720, pixel_sha256: String(repeating: "a", count: 64))
        let mark = Mark(disposition: "labeled", cid: nil, evidence: evidence, labels: Labels(match: "kept"))
        var original = Workspace(task: TaskFile(task_id: "deletion", frames: frames, results: [frames[1].id: mark]))
        original.index = 1
        original.previousMarks = [frames[1].id: mark]
        original.drafts = [frames[1].id: FrameDraft(source: clip, time_ms: 1000, cid: nil, evidence: evidence, labels: Labels(match: "draft"), relabel: true)]
        original.videos[clip.key] = LocalVideo(filename: "retained-video.mp4", displayName: "source.mp4")
        let removed = try original.removingFrame(id: frames[1].id)
        try require(removed.task.frames == [frames[0], frames[2]] && removed.index == 1 &&
                    removed.task.results?[frames[1].id] == nil && removed.drafts?[frames[1].id] == nil &&
                    removed.previousMarks?[frames[1].id] == nil && removed.videos[clip.key]?.filename == "retained-video.mp4",
                    "Deletion changed neighboring frame identities, left an exported label, or removed the video.")
        let restarted = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(removed)).validated()
        let restored = try restarted.restoringRemovedFrame()
        try require(restored.task == original.task && restored.drafts == original.drafts && restored.previousMarks == original.previousMarks && restored.index == 1,
                    "Undo after restart did not restore exact frame IDs, saved labels, drafts and prior labels.")
        try require(original.task.frames.count == 3 && original.task.results?[frames[1].id] == mark, "Deletion mutated its source before persistence.")
        try require((try? removed.removingFrame(id: "stale-id")) == nil, "A stale deletion removed a different frame.")
        var empty = original
        for frame in frames { empty = try empty.removingFrame(id: frame.id) }
        empty = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(empty)).validated()
        try require(empty.task.frames.isEmpty && empty.index == 0 && empty.sources == [clip] && empty.hasUnexported &&
                    empty.videos[clip.key]?.filename == "retained-video.mp4", "Deleting every frame lost the source or broke empty-task recovery.")
        for _ in frames { empty = try empty.restoringRemovedFrame() }
        try require(empty.task == original.task && empty.drafts == original.drafts, "Repeated undo lost original order or annotations.")
        var library = WorkspaceLibrary(selected: pending.task.task_id, workspaces: [pending.task.task_id: pending])
        _ = try library.setVideo(LocalVideo(filename: "pending.mp4", displayName: "pending"), taskID: pending.task.task_id, clipKey: clip.key)
        try require(library.workspaces[pending.task.task_id]?.videos[clip.key] != nil, "A timestamp-free task could not bind its first video.")
        print("Frame selection: actual sorted PTS sampling, bounds, empty pending task/video binding, deletion/export exclusion, repeated undo/restart, labels/drafts/source preservation and stale request guards verified.")
    }
}

enum VerifyWorkflow {
    static func run() throws {
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw LabelError(message) } }
        let clip = Clip(bvid: "BV1MZ2zzZEmz", cid: 44905204107, part: 1)
        var ledger = DownloadLedger()
        let id = ledger.acquire(clip: clip, taskID: "task-a")
        let shared = ledger.acquire(clip: clip, taskID: "task-b")
        try require(id == shared && ledger.jobs.count == 1 && ledger.jobs[id]?.taskIDs.count == 2,
                    "Frames/tasks for one video started duplicate transfers.")
        let attempt = UUID(), obsolete = UUID()
        ledger.jobs[id]?.attempt = attempt; ledger.jobs[id]?.phase = .downloading
        ledger.jobs[id]?.progress(attempt: attempt, received: 1234, expected: -1)
        try require(ledger.jobs[id]?.fraction == nil && ledger.jobs[id]?.received == 1234, "Unknown bytes produced a percentage.")
        ledger.jobs[id]?.progress(attempt: obsolete, received: 99999, expected: 100000)
        try require(ledger.jobs[id]?.received == 1234, "An obsolete attempt changed progress.")
        ledger.jobs[id]?.progress(attempt: attempt, received: 2500, expected: 10000)
        try require(ledger.jobs[id]?.fraction == 0.25, "Progress is not based on transferred bytes.")
        var recovered = try JSONDecoder().decode(DownloadLedger.self, from: JSONEncoder().encode(ledger))
        recovered.reconcile(liveAttempts: [attempt], stagedAttempts: [])
        try require(recovered.jobs[id]?.phase == .downloading && recovered.jobs[id]?.attempt == attempt, "A live task lost identity on recovery.")
        recovered.reconcile(liveAttempts: [], stagedAttempts: [attempt])
        try require(recovered.jobs[id]?.phase == .verifying, "A durable completed file was not recovered.")
        recovered.jobs[id]?.phase = .downloading
        recovered.reconcile(liveAttempts: [], stagedAttempts: [])
        try require(recovered.jobs[id]?.phase == .failed, "A missing system task stayed active forever.")
        recovered.jobs[id]?.phase = .verifying
        recovered.reconcile(liveAttempts: [], stagedAttempts: [])
        try require(recovered.jobs[id]?.phase == .failed, "A lost incoming file stayed in verification forever.")
        for terminal in [DownloadPhase.cancelled, .failed, .ready] {
            recovered.jobs[id]?.finish(terminal)
            recovered.jobs[id]?.progress(attempt: attempt, received: 99999, expected: 100000)
            recovered.reconcile(liveAttempts: [attempt], stagedAttempts: [attempt])
            try require(recovered.jobs[id]?.phase == terminal && recovered.jobs[id]?.fraction == 0.25 &&
                        recovered.jobs[id]?.sessionTaskID == nil && recovered.jobs[id]?.accepts(attempt) == false,
                        "A cancelled/finished task was resurrected by a late callback.")
            try require(DownloadActivityPolicy.action(for: recovered.jobs[id], duplicate: false) == .finish,
                        "An activity was not ended after cancellation, failure or completion.")
        }
        let active = ledger.jobs[id]!
        try require(DownloadActivityPolicy.action(for: active, duplicate: false) == .update &&
                    DownloadActivityPolicy.action(for: active, duplicate: true) == .remove &&
                    DownloadActivityPolicy.action(for: nil, duplicate: false) == .remove,
                    "Existing, duplicate or orphan activities were not reconciled.")
        try require(DownloadActivityPolicy.mayRequest(active, retained: false, alreadyRequested: false, foreground: true, enabled: true),
                    "An eligible foreground download cannot request its activity.")
        for flags in [(true, false, true, true), (false, true, true, true),
                      (false, false, false, true), (false, false, true, false)] {
            try require(!DownloadActivityPolicy.mayRequest(active, retained: flags.0, alreadyRequested: flags.1,
                foreground: flags.2, enabled: flags.3), "Activity denial/dismissal or recovery started a duplicate activity.")
        }
        var unowned = active; unowned.taskIDs = []
        try require(DownloadActivityPolicy.action(for: unowned, duplicate: false) == .remove,
                    "An unowned activity was retained.")
        try require(ledger.jobs[id] == active, "Optional activity availability changed the underlying transfer.")
        let direct = URL(string: "https://media.example.org/video.mp4?token=private")!
        try require(BackgroundMediaBoundary.accepts(canonical: direct, final: direct, redirects: 0), "Direct HTTPS media was rejected.")
        for final in [URL(string: "http://media.example.org/video.mp4")!, URL(string: "https://other.example.org/video.mp4")!, URL(string: "https://127.0.0.1/a")!] {
            try require(!BackgroundMediaBoundary.accepts(canonical: direct, final: final, redirects: 0), "Changed background final URL was accepted.")
        }
        try require(!BackgroundMediaBoundary.accepts(canonical: direct, final: direct, redirects: 2), "An observed background redirect was accepted.")

        let first = FrameRequest(frame_id: "frame-a", source: clip, time_ms: 500)
        let second = FrameRequest(frame_id: "frame-b", source: clip, time_ms: 1000)
        let evidence = Evidence(value: 500, timescale: 1000, width: 1280, height: 720, pixel_sha256: String(repeating: "a", count: 64))
        let secondEvidence = Evidence(value: 1000, timescale: 1000, width: 1280, height: 720, pixel_sha256: String(repeating: "b", count: 64))
        let old = Mark(disposition: "labeled", cid: clip.cid, evidence: evidence, labels: Labels(game_state: "in_game"))
        let neighbor = Mark(disposition: "labeled", cid: clip.cid, evidence: secondEvidence, labels: Labels(view: "scout"))
        var workspace = Workspace(task: TaskFile(task_id: "edit", frames: [first, second], results: [first.id: old, second.id: neighbor]))
        try workspace.editFrame(first, evidence: evidence, cid: clip.cid, relabel: true) { $0.phase = "prep" }
        try require(workspace.task.results?[first.id] == old && workspace.task.results?[second.id] == neighbor,
                    "Relabeling overwrote committed records before Save.")
        let roundtrip = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(workspace))
        try require(roundtrip.drafts?[first.id]?.labels.phase == "prep", "Navigation/relaunch lost the local draft.")
        try workspace.editFrame(first, evidence: evidence, cid: clip.cid, clear: true)
        try workspace.editFrame(first, evidence: evidence, cid: clip.cid, clear: true)
        try require(workspace.drafts?[first.id]?.labels == Labels() && workspace.drafts?[first.id]?.clearedLabels?.phase == "prep",
                    "Clearing is not safely reversible.")
        try require(workspace.task.results?[second.id] == neighbor && workspace.task.results?[first.id] == old,
                    "Clear affected another frame or destroyed the old mark.")
        var wrong = evidence; wrong.pixel_sha256 = String(repeating: "c", count: 64)
        try require((try? workspace.commitFrame(first, evidence: wrong, cid: clip.cid)) == nil, "A draft was saved onto a different screenshot.")
        try workspace.commitFrame(first, evidence: evidence, cid: clip.cid)
        try require(workspace.previousMarks?[first.id] == old && workspace.task.results?[second.id] == neighbor && workspace.drafts?[first.id] == nil,
                    "Save lost rollback or changed the neighboring frame.")
        try require(workspace.task.results?[first.id]?.labels == Labels(), "Unknown fields were promoted to true labels.")
        let exported = try JSONDecoder().decode(TaskFile.self, from: workspace.task.json()).validated()
        try require(exported.results?[first.id]?.evidence == evidence && exported.frames == [first, second], "Relabeling changed video/time/pixel identity.")

        // Completion is one replacement transaction; caller persists before publishing it.
        var sequential = Workspace(task: TaskFile(task_id: "complete", frames: [first, second]))
        try sequential.editFrame(first, evidence: evidence, cid: clip.cid) { $0.match = "latest-first" }
        let untouched = sequential
        let (advanced, outcome) = try sequential.completingFrame(expectedID: first.id, evidence: evidence, cid: clip.cid, advance: true)
        try require(outcome == .next && advanced.index == 1 && advanced.task.results?[first.id]?.labels?.match == "latest-first" &&
                    advanced.task.results?[second.id] == nil && advanced.drafts?[first.id] == nil,
                    "One completion did not save the latest field and advance exactly one frame.")
        try require(sequential.index == untouched.index && sequential.task == untouched.task && sequential.drafts == untouched.drafts, "Preparing completion mutated state before persistence succeeded.")
        try require((try? advanced.completingFrame(expectedID: first.id, evidence: evidence, cid: clip.cid, advance: true)) == nil,
                    "A repeated completion saved the previous frame into its neighbor.")
        sequential = advanced
        try sequential.editFrame(second, evidence: secondEvidence, cid: clip.cid) { $0.match = "latest-second" }
        let (finished, last) = try sequential.completingFrame(expectedID: second.id, evidence: secondEvidence, cid: clip.cid, advance: true)
        try require(last == .finished && finished.index == 1 && finished.task.results?.count == 2 &&
                    finished.task.results?[first.id]?.labels?.match == "latest-first" &&
                    finished.task.results?[second.id]?.labels?.match == "latest-second", "Last-frame completion or frame isolation failed.")
        print("Download recovery, true/unknown progress, cancellation, ActivityKit terminal/duplicate/denial policy, redirect boundary, isolated drafts, safe clear/relabel and rollback verified.")
    }
}
