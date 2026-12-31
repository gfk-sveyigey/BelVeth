import Foundation

struct TransferReceipt: Codable {
    var attempt: UUID
    var finalURL: URL?
    var status: Int
    var mime: String?
    var redirects: Int?
    var errorCode: Int?
}

enum TransferEvent {
    case progress(UUID, Int64, Int64)
    case staged(UUID)
    case completed(UUID, TransferReceipt)
    case waiting(UUID)
}

// The delegate moves the temporary URL synchronously before returning. Its durable
// receipt lets the app recover even if it is terminated before its actor handles events.
final class BackgroundTransport: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let identifier = "org.belveth.FrameLabeler.video-downloads.v1"
    let directory: URL
    let onEvent: @MainActor (TransferEvent) -> Void
    let onFinished: @MainActor (@escaping () -> Void) -> Void
    private var metrics = [UUID: Int]() // Serial delegate queue only.
    private let completionLock = NSLock()
    private var backgroundCompletion: (() -> Void)?
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 7 * 24 * 3600
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "BelVeth.background-download-events"
        return URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }()

    init(directory: URL, onEvent: @escaping @MainActor (TransferEvent) -> Void,
         onFinished: @escaping @MainActor (@escaping () -> Void) -> Void) {
        self.directory = directory
        self.onEvent = onEvent
        self.onFinished = onFinished
        super.init()
    }

    func reconnect() { _ = session }
    func allTasks() async -> [URLSessionTask] { await session.allTasks }
    func task(request: URLRequest, attempt: UUID) -> URLSessionDownloadTask {
        let task = session.downloadTask(with: request)
        task.taskDescription = attempt.uuidString
        return task
    }
    func finishBackgroundEvents(_ completion: @escaping () -> Void) {
        completionLock.lock()
        backgroundCompletion = completion
        completionLock.unlock()
        reconnect()
    }
    func stagedURL(_ attempt: UUID) -> URL { directory.appending(path: attempt.uuidString + ".mp4") }
    func receiptURL(_ attempt: UUID) -> URL { directory.appending(path: attempt.uuidString + ".json") }
    func receipt(_ attempt: UUID) -> TransferReceipt? {
        guard let data = try? Data(contentsOf: receiptURL(attempt)) else { return nil }
        return try? JSONDecoder().decode(TransferReceipt.self, from: data)
    }
    func discard(_ attempt: UUID) {
        try? FileManager.default.removeItem(at: stagedURL(attempt))
        try? FileManager.default.removeItem(at: receiptURL(attempt))
    }
    private func emit(_ event: TransferEvent) {
        DispatchQueue.main.async { self.onEvent(event) }
    }
    private func identity(_ task: URLSessionTask) -> UUID? { task.taskDescription.flatMap(UUID.init(uuidString:)) }
    private func response(_ task: URLSessionTask, attempt: UUID, error: Error? = nil) -> TransferReceipt {
        let http = task.response as? HTTPURLResponse
        return TransferReceipt(attempt: attempt, finalURL: http?.url, status: http?.statusCode ?? 0,
                               mime: http?.mimeType, redirects: metrics[attempt], errorCode: (error as NSError?)?.code)
    }
    private func persist(_ receipt: TransferReceipt) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try JSONEncoder().encode(receipt).write(to: receiptURL(receipt.attempt), options: .atomic)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let id = identity(downloadTask) else { return }
        emit(.progress(id, totalBytesWritten, totalBytesExpectedToWrite))
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didResumeAtOffset fileOffset: Int64, expectedTotalBytes: Int64) {
        guard let id = identity(downloadTask) else { return }
        emit(.progress(id, fileOffset, expectedTotalBytes))
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = identity(downloadTask) else { return }
        do {
            try persist(response(downloadTask, attempt: id))
            let target = stagedURL(id)
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.moveItem(at: location, to: target)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                                  ofItemAtPath: target.path)
            emit(.staged(id))
        } catch {
            var receipt = response(downloadTask, attempt: id)
            receipt.errorCode = NSFileWriteUnknownError
            try? persist(receipt)
            emit(.completed(id, receipt))
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let id = identity(task) else { return }
        self.metrics[id] = metrics.redirectCount
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = identity(task) else { return }
        var receipt = response(task, attempt: id, error: error)
        if receipt.errorCode == nil { receipt.errorCode = self.receipt(id)?.errorCode }
        try? persist(receipt)
        metrics[id] = nil
        emit(.completed(id, receipt))
    }
    func urlSession(_ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask) {
        if let id = identity(task) { emit(.waiting(id)) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                          ? .performDefaultHandling : .rejectProtectionSpace, nil)
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        completionLock.lock()
        let completion = backgroundCompletion
        backgroundCompletion = nil
        completionLock.unlock()
        if let completion { DispatchQueue.main.async { self.onFinished(completion) } }
    }
}
