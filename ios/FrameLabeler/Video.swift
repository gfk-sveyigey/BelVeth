import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation

final class Bilibili {
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 35
        configuration.timeoutIntervalForResource = 900
        return URLSession(configuration: configuration)
    }()

    private func request(_ url: URL, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Version/17.0 Mobile Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        return request
    }

    private func check(_ response: URLResponse, stage: String) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let detail: String
            switch status {
            case 401, 403, 407, 451: detail = "访问受限"
            case 300...399: detail = "服务器未提供可跟随的重定向"
            default: detail = "请求失败"
            }
            let host = response.url?.host ?? "未知站点"
            if (300...399).contains(status), let http = response as? HTTPURLResponse {
                let location = http.value(forHTTPHeaderField: "Location")
                let target = location.flatMap { URL(string: $0, relativeTo: http.url)?.absoluteURL.host }
                let failure = RedirectFailure(reason: target == nil ? .unavailable : .untrusted,
                                              status: status, origin: host, destination: target ?? "无目标")
                throw LabelError("\(stage) · \(failure.message)")
            }
            throw LabelError("\(stage) · \(detail)（HTTP \(status)，\(host)）。请核对公开访问权限，或导入授权视频。")
        }
    }

    private func networkFailure(_ error: Error, stage: String) -> Error {
        if Task.isCancelled { return CancellationError() }
        let code = (error as NSError).code
        return LabelError("网络连接失败（\(stage)，错误代码 \(code)）。请检查网络后重试。")
    }

    private func metadata(_ request: URLRequest, stage: String) async throws -> (Data, URLResponse) {
        let redirects = BilibiliRedirects(request)
        let result: (Data, URLResponse)
        do { result = try await session.data(for: request, delegate: redirects) }
        catch {
            try Task.checkCancellation()
            if let failure = redirects.failure { throw LabelError("\(stage) · \(failure.message)") }
            throw networkFailure(error, stage: stage)
        }
        if let failure = redirects.failure { throw LabelError("\(stage) · \(failure.message)") }
        return result
    }

    func resolve(_ input: String, part override: Int?) async throws -> Clip {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawURL = input.hasPrefix("BV") ? "https://www.bilibili.com/video/\(input)" : input
        guard var url = URL(string: rawURL), BilibiliHosts.secure(url), url.host.map(BilibiliHosts.pages.contains) == true else {
            throw LabelError("请输入 B站 HTTPS 视频链接、b23.tv 短链接或 BV 号。")
        }
        if url.host == "b23.tv" {
            let (_, response) = try await metadata(request(url, method: "HEAD"), stage: "B站短链接")
            try check(response, stage: "B站短链接")
            guard let resolved = response.url else { throw LabelError("无法解析短链接。") }
            url = resolved
        }
        let parts = url.pathComponents
        guard parts.count == 3, parts[1] == "video",
              parts[2].count == 12,
              parts[2].range(of: "^BV[A-Za-z0-9]{10}$", options: .regularExpression) != nil else {
            throw LabelError("链接未指向 BV 视频。短链接无法解析时，可粘贴完整视频链接。")
        }
        let partQuery = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "p" }
        let part = override ?? (partQuery == nil ? 1 : Int(partQuery?.value ?? "") ?? 0)
        return Clip(bvid: parts[2], cid: try await cid(bvid: parts[2], part: part), part: part, local_id: nil)
    }

    private struct Envelope<Payload: Decodable>: Decodable {
        var code: Int
        var data: Payload?
    }

    private struct VideoInfo: Decodable {
        struct Page: Decodable { var page: Int; var cid: Int64 }
        var pages: [Page]
    }

    private func api<Payload: Decodable>(_ path: String, _ query: [URLQueryItem]) async throws -> Payload {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.bilibili.com"
        components.path = path
        components.queryItems = query
        guard let url = components.url else { throw LabelError("无法构造 B站请求。") }
        let stage = path == "/x/web-interface/view" ? "B站 API · 分 P 信息" : "B站 API · 播放信息"
        var apiRequest = request(url)
        apiRequest.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await metadata(apiRequest, stage: stage)
        try check(response, stage: stage)
        guard let envelope = try? JSONDecoder().decode(Envelope<Payload>.self, from: data) else {
            throw LabelError("\(stage)响应格式不受支持。")
        }
        guard envelope.code == 0, let payload = envelope.data else {
            throw LabelError("\(stage)未提供公开数据（代码 \(envelope.code)）。请核对权限或导入授权视频。")
        }
        return payload
    }

    func cid(bvid: String, part: Int) async throws -> Int64 {
        let info: VideoInfo = try await api("/x/web-interface/view", [.init(name: "bvid", value: bvid)])
        guard let cid = info.pages.first(where: { $0.page == part })?.cid, cid > 0 else {
            throw LabelError("此视频没有第 \(part) 分 P。")
        }
        return cid
    }

    func downloadVideo(bvid: String, cid: Int64, to target: URL) async throws {
        try await MediaCandidateSearch.run(
            published: { try await self.publishedVideoURLs(bvid: bvid, cid: cid) },
            lookup: { host in await Task.detached { PublicMediaHost.resolve(host) }.value },
            download: { url in try await self.downloadCandidate(url, bvid: bvid, to: target) }
        )
    }

    func publishedVideoURLs(bvid: String, cid: Int64) async throws -> [URL] {
        func play(fnval: String) async throws -> BilibiliVideoQuality.PlayInfo {
            try await api("/x/player/playurl", [
                .init(name: "bvid", value: bvid), .init(name: "cid", value: String(cid)),
                .init(name: "qn", value: "80"), .init(name: "fnval", value: fnval)
            ])
        }
        return try await BilibiliVideoQuality.publishedCandidates(
            dash: { try await play(fnval: "16") },
            progressive: { try await play(fnval: "0") }
        )
    }

    func prepareBackground(_ url: URL, bvid: String) async throws -> (URLRequest, Int64?) {
        guard BilibiliHosts.secure(url), let host = url.host, PublicMediaHost.eligibleName(host) else {
            throw LabelError("视频候选不是合格的 HTTPS 地址。")
        }
        let dns = await Task.detached { PublicMediaHost.resolve(host) }.value
        guard dns.usable else { throw MediaCandidateFailure.retry("\(host)：\(dns.description)") }
        var probe = request(url)
        probe.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        probe.setValue("https://www.bilibili.com/video/\(bvid)/", forHTTPHeaderField: "Referer")
        let redirects = BilibiliRedirects(probe, publicMedia: true)
        let response: URLResponse
        do {
            // Some eligible CDNs reject HEAD while serving GET correctly. Stream only
            // until response headers, then cancel; a server ignoring Range cannot make
            // this preflight buffer the complete movie or become the real download.
            let (bytes, received) = try await session.bytes(for: probe, delegate: redirects)
            bytes.task.cancel()
            response = received
        }
        catch {
            try Task.checkCancellation()
            if let failure = redirects.failure {
                if failure.canTryBackup { throw MediaCandidateFailure.retry(failure.message) }
                throw LabelError(failure.message)
            }
            if let error = error as? URLError, Self.isTLSFailure(error) { throw error }
            throw MediaCandidateFailure.retry("\(host)：直达地址预检失败。")
        }
        if let failure = redirects.finalFailure(for: response) {
            if failure.canTryBackup { throw MediaCandidateFailure.retry(failure.message) }
            throw LabelError(failure.message)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 || status == 405 || (500...599).contains(status) {
            throw MediaCandidateFailure.retry("\(host)：直达地址预检 HTTP \(status)。")
        }
        if status != 206 { try check(response, stage: "独立视频轨预检") }
        guard let direct = response.url, BilibiliHosts.secure(direct), direct.fragment == nil,
              direct.host.map(PublicMediaHost.eligibleName) == true else {
            throw LabelError("预检未返回合格的直达 HTTPS 地址。")
        }
        var download = request(direct)
        // Only public, nonidentifying headers cross into the system-owned transfer.
        download.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        let rangeTotal = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range")?
            .split(separator: "/").last.flatMap { Int64($0) }
        let expected = status == 206 ? rangeTotal : (response.expectedContentLength > 0 ? response.expectedContentLength : nil)
        return (download, expected)
    }

    static func isTLSFailure(_ error: URLError) -> Bool {
        [.secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
         .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot,
         .appTransportSecurityRequiresSecureConnection].contains(error.code)
    }

    private func downloadCandidate(_ url: URL, bvid: String, to target: URL) async throws {
        func rejectRedirect(_ failure: RedirectFailure) throws -> Never {
            let message = "独立视频轨重定向：\(failure.message)"
            if failure.canTryBackup { throw MediaCandidateFailure.retry(message) }
            throw LabelError(message)
        }

        var download = request(url)
        let host = url.host ?? "未知"
        download.setValue("https://www.bilibili.com/video/\(bvid)/", forHTTPHeaderField: "Referer")
        let redirects = BilibiliRedirects(download, publicMedia: true)
        let temporary: URL
        let response: URLResponse
        do { (temporary, response) = try await session.download(for: download, delegate: redirects) }
        catch {
            try Task.checkCancellation()
            if let failure = redirects.failure { try rejectRedirect(failure) }
            if let error = error as? URLError,
               [.secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .appTransportSecurityRequiresSecureConnection].contains(error.code) {
                throw networkFailure(error, stage: "独立视频轨")
            }
            throw MediaCandidateFailure.retry("\(host)：\(networkFailure(error, stage: "独立视频轨").localizedDescription)")
        }
        defer { try? FileManager.default.removeItem(at: temporary) }
        if let failure = redirects.finalFailure(for: response) { try rejectRedirect(failure) }
        do { try check(response, stage: "独立视频轨下载") }
        catch {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 || (500...599).contains(status) {
                throw MediaCandidateFailure.retry(error.localizedDescription)
            }
            throw error
        }
        guard ["video/mp4", "application/mp4", "application/octet-stream"].contains(response.mimeType ?? "") else {
            throw LabelError("视频轨格式错误：服务器未返回 MP4 视频轨。")
        }
        try Task.checkCancellation()
        do {
            let prepared = try await RemoteVideoValidation.prepare(at: temporary, videoOnly: target)
            try Task.checkCancellation()
            if prepared.url != target { try FileManager.default.moveItem(at: prepared.url, to: target) }
        } catch {
            try? FileManager.default.removeItem(at: target)
            try Task.checkCancellation()
            throw MediaCandidateFailure.retry("\(host)：\(error.localizedDescription)")
        }
    }
}

struct DecodedFrame {
    var image: CGImage
    var evidence: Evidence
    var cid: Int64?
}

enum FrameSampler {
    static func timestamps(_ url: URL, plan: FrameSamplingPlan) async throws -> [Int64] {
        try await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard tracks.count == 1, let track = tracks.first else { throw LabelError("需要一条可辨认的主视频轨。") }
            let range = try await track.load(.timeRange)
            let segments = try await track.load(.segments).filter { !$0.isEmpty }
            guard range.start.isNumeric, range.end.isNumeric, range.duration.seconds > 0 else {
                throw LabelError("无法读取视频的真实时间轴。")
            }
            let reader = try AVAssetReader(asset: asset)
            // Read compressed sample timings only; no image decoding or frame cache.
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw LabelError("此视频无法自动读取帧时间，请改用手动时间戳。") }
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? LabelError("无法开始读取视频时间轴。") }
            defer { if reader.status == .reading { reader.cancelReading() } }
            var times = [Int64]()
            while reader.status == .reading {
                try Task.checkCancellation()
                let hasSample = try autoreleasepool { () throws -> Bool in
                    guard let buffer = output.copyNextSampleBuffer() else { return false }
                    for index in 0..<CMSampleBufferGetNumSamples(buffer) {
                        var info = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid)
                        guard CMSampleBufferGetSampleTimingInfo(buffer, at: index, timingInfoOut: &info) == 0 else {
                            throw LabelError("视频包含无法读取的帧时间。")
                        }
                        let mediaPTS = info.presentationTimeStamp
                        guard mediaPTS.isNumeric, mediaPTS.epoch == 0 else { continue }
                        // Compressed reader samples use the underlying media clock.
                        // Map each visible edit segment into the asset timeline used
                        // by AVAssetImageGenerator, including empty leading edits.
                        for segment in segments {
                            let mapping = segment.timeMapping
                            guard CMTimeRangeContainsTime(mapping.source, time: mediaPTS) else { continue }
                            let pts = CMTimeMapTimeFromRangeToRange(mediaPTS, fromRange: mapping.source, toRange: mapping.target)
                            guard pts.isNumeric, pts.epoch == 0, CMTimeCompare(pts, range.start) >= 0, CMTimeCompare(pts, range.end) < 0 else { continue }
                            // Keep rational timing exact: floating-point ceil can turn an
                            // integral PTS such as 280 ms into an unintended 281 ms.
                            let milliseconds = CMTimeConvertScale(pts, timescale: 1000, method: .roundTowardPositiveInfinity)
                            guard milliseconds.isNumeric, (0...604_800_000).contains(milliseconds.value),
                                  CMTimeCompare(milliseconds, range.end) < 0 else { continue }
                            times.append(milliseconds.value)
                            guard times.count <= (plan.mode == .everyFrame ? 100_001 : 10_000_000) else {
                                throw LabelError("视频帧数过多，请按间隔取帧或先剪短视频。")
                            }
                        }
                    }
                    return true
                }
                if !hasSample { break }
            }
            guard reader.status == .completed else { throw reader.error ?? LabelError("视频时间轴未读取完整，请重试。") }
            return try plan.selecting(times)
        }.value
    }
}

enum FrameDecoder {
    static func decode(_ url: URL, at ms: Int64, cid: Int64?, videoOnly: Bool,
                       previewAt: Int64? = nil, restore: Evidence? = nil) async throws -> DecodedFrame {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let videos = try await asset.loadTracks(withMediaType: .video)
        guard videos.count == 1, let track = videos.first else {
            throw LabelError("需要一条可辨认的主视频轨。")
        }
        if videoOnly {
            let audio = try await asset.loadTracks(withMediaType: .audio)
            guard audio.isEmpty else { throw LabelError("远程轨含音频，无法用于抽帧。") }
        }
        let range = try await track.load(.timeRange)
        let target = restore.map { CMTime(value: $0.value, timescale: $0.timescale) } ??
            CMTime(value: previewAt ?? ms, timescale: 1000)
        guard range.start.isNumeric, range.end.isNumeric, range.duration.seconds > 0 else {
            throw LabelError("无法确认视频轨时间轴。")
        }
        guard CMTimeCompare(target, range.start) >= 0, CMTimeCompare(target, range.end) < 0 else {
            let start = (range.start.seconds * 1000).formatted(.number.precision(.fractionLength(3)))
            let end = (range.end.seconds * 1000).formatted(.number.precision(.fractionLength(3)))
            throw LabelError("时间超出视频轨范围（\(start) 至 \(end) 毫秒）。请检查轨道起点、剪切或重封装偏移。")
        }
        let fps = Double(try await track.load(.nominalFrameRate))
        let automatic = Evidence.automaticTolerance(fps: fps)
        let window = restore != nil ? 0 : (previewAt == nil ? automatic : 2000.0)
        func image(within limit: Double) async throws -> (image: CGImage, actualTime: CMTime) {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.apertureMode = .encodedPixels
            generator.maximumSize = .zero // Preserve source pixels.
            defer { generator.cancelAllCGImageGeneration() }
            let tolerance = CMTime(seconds: limit / 1000, preferredTimescale: 1_000_000)
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
            return try await withTaskCancellationHandler {
                try await generator.image(at: target)
            } onCancel: {
                generator.cancelAllCGImageGeneration()
            }
        }

        let decoded: (image: CGImage, actualTime: CMTime)
        do {
            if previewAt != nil, restore == nil {
                if let nearby = try? await image(within: automatic),
                   nearby.actualTime.isNumeric,
                   abs((nearby.actualTime.seconds - target.seconds) * 1000) <= automatic + 0.001 {
                    decoded = nearby
                } else {
                    try Task.checkCancellation()
                    decoded = try await image(within: window)
                }
            } else if restore == nil {
                // Generated integer requests are less than 1 ms after the sample
                // PTS. Prefer that frame before allowing the wider nearest-frame
                // window used by arbitrary hand-entered timestamps.
                let preciseWindow = min(automatic, 1.0)
                if let precise = try? await image(within: 0),
                   precise.actualTime.isNumeric,
                   abs((precise.actualTime.seconds - target.seconds) * 1000) <= preciseWindow + 0.001 {
                    decoded = precise
                } else {
                    try Task.checkCancellation()
                    decoded = try await image(within: window)
                }
            } else {
                decoded = try await image(within: window)
            }
        } catch {
            try Task.checkCancellation()
            let failure = error as NSError
            throw LabelError("解码未返回图像（请求 \(ms) 毫秒）。可核对容器时间轴或预览其它时间。\(failure.domain) \(failure.code)：\(failure.localizedDescription)；\(failure.userInfo[NSUnderlyingErrorKey].map { String(describing: $0) } ?? "")")
        }
        try Task.checkCancellation()
        let pts = decoded.actualTime
        guard pts.isNumeric, pts.epoch == 0, pts.timescale > 0,
              CMTimeCompare(pts, range.start) >= 0, CMTimeCompare(pts, range.end) < 0 else {
            throw LabelError("解码器返回的实际帧时间不在视频轨内。")
        }
        let offset = pts.seconds * 1000 - Double(ms)
        let windowAnchor = target.seconds * 1000
        guard abs(pts.seconds * 1000 - windowAnchor) <= window + 0.001 else {
            throw LabelError("实际 PTS 为 \(pts.seconds * 1000) 毫秒，与预览或请求位置的偏差超过 \(window) 毫秒。请手动调整预览时间。")
        }
        let width = decoded.image.width
        let height = decoded.image.height
        guard width > 0, height > 0 else { throw LabelError("解码器返回无效像素尺寸。") }
        if videoOnly { try BilibiliVideoQuality.require(VideoDimensions(width: width, height: height)) }
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = bitmap.data else {
            throw LabelError("无法校验原帧像素。")
        }
        bitmap.draw(decoded.image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let digest = SHA256.hash(data: Data(bytes: pixels, count: width * height * 4))
            .map { String(format: "%02x", $0) }.joined()
        let selection = restore?.selection ?? (previewAt == nil ? "nearest" : "manual")
        return DecodedFrame(image: decoded.image,
                            evidence: Evidence(value: pts.value, timescale: pts.timescale,
                                               width: width, height: height, pixel_sha256: digest,
                                               selection: selection, delta_ms: offset,
                                               tolerance_ms: selection == "nearest" ? (restore?.tolerance_ms ?? automatic) : nil),
                            cid: cid)
    }
}

// Validate the completed media before accepting it into the shared download cache.
enum RemoteVideoValidation {
    // The system download can be an independent track or a progressive MP4.
    // Cache/decoding always receive just the original video track. Passthrough
    // preserves encoded pixels; inserting at the original start preserves PTS.
    static func prepare(at source: URL, videoOnly destination: URL) async throws -> (url: URL, dimensions: VideoDimensions) {
        let asset = AVURLAsset(url: source)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let playable = try await asset.load(.isPlayable)
        let protected = try await asset.load(.hasProtectedContent)
        guard videos.count == 1, let track = videos.first, playable, !protected else {
            throw LabelError("服务器未返回可解码的单视频轨媒体。")
        }
        let size = try await track.load(.naturalSize)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              size.width < 100_000, size.height < 100_000 else {
            throw LabelError("下载视频缺少有效尺寸，无法确认 720p。" + BilibiliVideoQuality.nextStep)
        }
        let originalDimensions = VideoDimensions(width: Int(size.width.rounded()), height: Int(size.height.rounded()))
        try BilibiliVideoQuality.require(originalDimensions)
        if audio.isEmpty { return (source, try await dimensions(at: source)) }

        guard source != destination, !FileManager.default.fileExists(atPath: destination.path) else {
            throw LabelError("视频轨处理目标已存在，未覆盖原文件。")
        }
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at: destination) } }
        let range = try await track.load(.timeRange)
        guard range.start.isNumeric, range.end.isNumeric, range.duration.seconds > 0,
              CMTimeCompare(range.start, .zero) >= 0 else {
            throw LabelError("无法保持此 MP4 的原视频时间轴。")
        }
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw LabelError("无法建立无音频视频轨。")
        }
        try video.insertTimeRange(range, of: track, at: range.start)
        video.preferredTransform = try await track.load(.preferredTransform)
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw LabelError("此 MP4 不支持保留原画质提取视频轨。")
        }
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await exporter.export(to: destination, as: .mp4)
        } onCancel: {
            exporter.cancelExport()
        }
        try Task.checkCancellation()
        let verified = try await dimensions(at: destination)
        guard verified == originalDimensions else {
            throw LabelError("提取后的视频尺寸与原片不一致，未作为原画质视频使用。")
        }
        let outputTrack = try await AVURLAsset(url: destination).loadTracks(withMediaType: .video)[0]
        let outputRange = try await outputTrack.load(.timeRange)
        guard abs(CMTimeSubtract(outputRange.start, range.start).seconds) <= 0.001,
              abs(CMTimeSubtract(outputRange.end, range.end).seconds) <= 0.001 else {
            throw LabelError("提取后的视频时间轴发生偏移，未替换原视频或标注。")
        }
        keep = true
        return (destination, verified)
    }

    static func dimensions(at url: URL) async throws -> VideoDimensions {
        let asset = AVURLAsset(url: url)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let playable = try await asset.load(.isPlayable)
        let protected = try await asset.load(.hasProtectedContent)
        guard videos.count == 1, let track = videos.first, audio.isEmpty, playable, !protected else {
            throw LabelError("服务器未返回可解码的无音频独立视频。")
        }
        let size = try await track.load(.naturalSize)
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0, size.width < 100_000, size.height < 100_000 else {
            throw LabelError("下载视频缺少有效尺寸，无法确认 720p。" + BilibiliVideoQuality.nextStep)
        }
        let dimensions = VideoDimensions(width: Int(size.width.rounded()), height: Int(size.height.rounded()))
        try BilibiliVideoQuality.require(dimensions)
        return dimensions
    }
}
