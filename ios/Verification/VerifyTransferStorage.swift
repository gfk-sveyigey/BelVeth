import Foundation

@main
struct VerifyTransferStorage {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = root.appendingPathComponent("incoming")
        let transport = BackgroundTransport(directory: incoming, onEvent: { _ in }, onFinished: { $0() })
        let task = URLSession.shared.downloadTask(with: URL(string: "https://media.example.org/authorized.mp4")!)
        let attempt = UUID()
        task.taskDescription = attempt.uuidString
        let temporary = root.appendingPathComponent("system-temporary-file")
        let bytes = Data("self-made transfer storage fixture".utf8)
        try bytes.write(to: temporary)
        transport.urlSession(URLSession.shared, downloadTask: task, didFinishDownloadingTo: temporary)
        guard !FileManager.default.fileExists(atPath: temporary.path),
              try Data(contentsOf: transport.stagedURL(attempt)) == bytes,
              transport.receipt(attempt)?.attempt == attempt else {
            throw LabelError("Temporary download did not become durable before the delegate returned.")
        }
        let reconnected = BackgroundTransport(directory: incoming, onEvent: { _ in }, onFinished: { $0() })
        guard reconnected.receipt(attempt)?.attempt == attempt,
              try Data(contentsOf: reconnected.stagedURL(attempt)) == bytes else {
            throw LabelError("Recreated transport lost its incoming file or receipt.")
        }
        transport.urlSession(URLSession.shared, task: task, didCompleteWithError: URLError(.networkConnectionLost))
        guard reconnected.receipt(attempt)?.errorCode == URLError.networkConnectionLost.rawValue else {
            throw LabelError("System completion failure was not persisted.")
        }
        reconnected.discard(attempt)
        guard !FileManager.default.fileExists(atPath: reconnected.stagedURL(attempt).path),
              reconnected.receipt(attempt) == nil else { throw LabelError("Cancelled/failed incoming files were retained.") }
        task.cancel()
        print("Native URLSession delegate: synchronous file handoff, receipt/recreation, durable failure and cleanup verified without network requests.")
    }
}
