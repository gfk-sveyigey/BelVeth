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
        print("Import storage: same-name copies, provider removal, invalid JSON/type cleanup, and persisted large-file binding.")
    }
}
