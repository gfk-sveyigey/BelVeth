import Foundation

enum VerifyImports {
    static func run(task: URL) async throws {
        let files = FileManager.default
        let scratch = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let provider = scratch.appendingPathComponent("provider")
        let sandbox = scratch.appendingPathComponent("sandbox")
        try files.createDirectory(at: provider, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: scratch) }
        try files.createDirectory(at: sandbox, withIntermediateDirectories: true)

        let providedJSON = provider.appendingPathComponent("task.json")
        try files.copyItem(at: task, to: providedJSON)
        let first = try await ImportStorage.beginCopy(providedJSON, kind: .task, into: sandbox).value
        let second = try await ImportStorage.beginCopy(providedJSON, kind: .task, into: sandbox).value
        try Verify.require(first != second, "Repeated same-name selections collide.")
        try files.removeItem(at: providedJSON)
        let decodedFirst = try ImportStorage.readTask(first)
        let decodedSecond = try ImportStorage.readTask(second)
        try Verify.require(decodedFirst == decodedSecond && !files.fileExists(atPath: first.path) &&
                           !files.fileExists(atPath: second.path), "JSON copies relied on the file provider or were not cleaned up.")

        try Data("invalid JSON".utf8).write(to: providedJSON)
        let invalid = try await ImportStorage.beginCopy(providedJSON, kind: .task, into: sandbox).value
        try Verify.require((try? ImportStorage.readTask(invalid)) == nil && !files.fileExists(atPath: invalid.path),
                           "Invalid JSON was accepted or left an orphan copy.")
        let wrongType = try? await ImportStorage.beginCopy(providedJSON, kind: .video, into: sandbox).value
        try Verify.require(wrongType == nil, "Wrong extension was accepted as video.")

        let video = provider.appendingPathComponent("large.mp4")
        _ = files.createFile(atPath: video.path, contents: nil)
        let handle = try FileHandle(forWritingTo: video)
        try handle.truncate(atOffset: 32 * 1024 * 1024)
        try handle.close()
        let copiedVideo = try await ImportStorage.beginCopy(video, kind: .video, into: sandbox).value
        try files.removeItem(at: video)
        let bindings = ["local": LocalVideo(filename: copiedVideo.lastPathComponent, displayName: video.lastPathComponent)]
        let restored = try JSONDecoder().decode([String: LocalVideo].self, from: JSONEncoder().encode(bindings))
        guard let filename = restored["local"]?.filename else { throw LabelError("Missing local binding.") }
        let reopened = sandbox.appendingPathComponent(filename)
        let size = try reopened.resourceValues(forKeys: [.fileSizeKey]).fileSize
        try Verify.require(reopened == copiedVideo && size == 32 * 1024 * 1024,
                           "Persisted movie copy depended on a transient source URL.")
        let request = decodedFirst.frames[0]
        let sourceKey = request.source.key
        var taskWithLabels = decodedFirst
        let originalEvidence = Evidence(value: request.time_ms, timescale: 1000, width: 852, height: 480,
                                        pixel_sha256: String(repeating: "a", count: 64))
        let originalMark = Mark(disposition: "labeled", cid: request.source.cid, evidence: originalEvidence, labels: Labels())
        taskWithLabels.results = [request.id: originalMark]
        let old = LocalVideo(filename: filename, displayName: "same.mp4")
        let taskID = taskWithLabels.task_id
        var library = WorkspaceLibrary(selected: taskID, workspaces: [
            taskID: Workspace(task: taskWithLabels, videos: [sourceKey: old])
        ])
        let before = try JSONEncoder().encode(library)
        let canceledSelection: URL? = nil
        if let canceledSelection {
            _ = try await ImportStorage.beginCopy(canceledSelection, kind: .video, into: sandbox).value
        }
        let failedReplacement = try? await ImportStorage.beginCopy(video, kind: .video, into: sandbox).value
        if let failedReplacement {
            _ = try library.setVideo(LocalVideo(filename: failedReplacement.lastPathComponent, displayName: "same.mp4"),
                                     taskID: taskID, clipKey: sourceKey)
        }
        try Verify.require(library.workspaces[taskID]?.videos[sourceKey]?.filename == old.filename &&
                           library.workspaces[taskID]?.task.results?[request.id] == originalMark,
                           "Cancellation or failed copy erased the binding or labels.")
        let replacement = LocalVideo(filename: UUID().uuidString + ".mp4", displayName: old.displayName)
        let oldUnused = try library.setVideo(replacement, taskID: taskID, clipKey: sourceKey)
        let after = try JSONDecoder().decode(WorkspaceLibrary.self, from: JSONEncoder().encode(library))
        try Verify.require(oldUnused == old.filename && after.workspaces[taskID]?.videos[sourceKey]?.filename == replacement.filename &&
                           after.workspaces[taskID]?.task.results?[request.id] == originalMark,
                           "Same-name replacement was not isolated after reopening, or changed labels.")
        var newEvidence = originalEvidence
        newEvidence.pixel_sha256 = String(repeating: "b", count: 64)
        try Verify.require(!originalEvidence.matchesPixelsAndSize(newEvidence), "Different video pixels passed old frame validation.")
        let replacementUnused = try library.setVideo(nil, taskID: taskID, clipKey: sourceKey)
        let detached = try JSONDecoder().decode(WorkspaceLibrary.self, from: JSONEncoder().encode(library))
        try Verify.require(replacementUnused == replacement.filename && detached.selected == taskID &&
                           detached.workspaces[taskID]?.videos[sourceKey] == nil &&
                           detached.workspaces[taskID]?.task.results?[request.id] == originalMark,
                           "Detaching did not survive reopening or lost the original labels.")
        var shared = try JSONDecoder().decode(WorkspaceLibrary.self, from: before)
        shared.workspaces["another"] = Workspace(task: taskWithLabels, videos: [sourceKey: old])
        let sharedUnused = try shared.setVideo(nil, taskID: taskID, clipKey: sourceKey)
        try Verify.require(sharedUnused == nil, "Detaching marked a shared file for deletion.")
        print("Bindings: cancellation and failed copy preserve labels, same-name replace and detach survive restart, changed pixels rejected.")
        print("Import storage: same-name copies, provider removal, invalid JSON/type cleanup, and persisted large-file binding.")
    }
}
