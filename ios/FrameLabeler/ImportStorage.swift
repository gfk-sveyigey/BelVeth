import Foundation

enum ImportStorage {
    enum Kind {
        case task, video

        func accepts(_ ext: String) -> Bool {
            switch self {
            case .task: ext == "json"
            case .video: ["mp4", "mov", "m4v"].contains(ext)
            }
        }
    }

    // Call from the picker callback to acquire any necessary access before it dismisses.
    static func beginCopy(_ source: URL, kind: Kind, into directory: URL) -> Task<URL, Error> {
        #if canImport(Darwin)
        let scoped = source.startAccessingSecurityScopedResource()
        #endif
        return Task.detached(priority: .userInitiated) {
            #if canImport(Darwin)
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            #endif
            return try copy(source, kind: kind, into: directory)
        }
    }

    private static func copy(_ source: URL, kind: Kind, into directory: URL) throws -> URL {
        let ext = source.pathExtension.lowercased()
        guard source.isFileURL, kind.accepts(ext) else {
            throw LabelError(kind == .task ? "请选择扩展名为 .json 的任务文件。" : "请选择 MP4、MOV 或 M4V 视频。")
        }
        let target = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        do {
            #if canImport(Darwin)
            var coordinationError: NSError?
            var outcome: Result<Void, Error>?
            NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { local in
                outcome = Result { try copyRegularFile(local, to: target) }
            }
            if let coordinationError { throw coordinationError }
            guard let outcome else { throw LabelError("文件供应商没有提供可读文件。") }
            try outcome.get()
            #else
            try copyRegularFile(source, to: target)
            #endif
            return target
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    private static func copyRegularFile(_ source: URL, to target: URL) throws {
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) > 0 else {
            throw LabelError("所选文件为空或无法作为普通文件读取。")
        }
        // FileManager copies without loading the whole video into memory.
        try FileManager.default.copyItem(at: source, to: target)
    }

    static func readTask(_ copy: URL) throws -> TaskFile {
        defer { try? FileManager.default.removeItem(at: copy) }
        return try JSONDecoder().decode(TaskFile.self, from: Data(contentsOf: copy)).validated()
    }
}
