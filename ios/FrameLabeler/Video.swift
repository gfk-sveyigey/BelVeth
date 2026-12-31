import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation
import UIKit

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

    private struct PlayInfo: Decodable {
        struct Dash: Decodable {
            struct Track: Decodable {
                var baseUrl: String?
                var base_url: String?
                var mimeType: String?
                var mime_type: String?
                var codecs: String?
                var backupUrl: [String]?
                var backup_url: [String]?
                var bandwidth: Int?
                var height: Int?
            }
            var video: [Track]?
        }
        var dash: Dash?
    }

    private func api<Payload: Decodable>(_ path: String, _ query: [URLQueryItem]) async throws -> Payload {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.bilibili.com"
        components.path = path
        components.queryItems = query
        guard let url = components.url else { throw LabelError("无法构造 B站请求。") }
        let stage = path == "/x/web-interface/view" ? "B站 API · 分 P 信息" : "B站 API · 播放信息"
        let (data, response) = try await metadata(request(url), stage: stage)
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
        let play: PlayInfo = try await api("/x/player/playurl", [
            .init(name: "bvid", value: bvid), .init(name: "cid", value: String(cid)),
            .init(name: "qn", value: "80"), .init(name: "fnval", value: "16")
        ])
        // Only DASH video representations are eligible. The audio and muxed lists are never decoded.
        let tracks = play.dash?.video?.filter {
            ($0.mimeType ?? $0.mime_type) == "video/mp4" && $0.codecs?.hasPrefix("avc1") == true
        }.sorted {
            ($0.height ?? 0, $0.bandwidth ?? 0) > ($1.height ?? 0, $1.bandwidth ?? 0)
        } ?? []
        var seen = Set<URL>()
        var urls = [URL]()
        for track in tracks {
            let primary = track.baseUrl ?? track.base_url ?? ""
            let backups = track.backupUrl ?? track.backup_url ?? []
            for address in [primary] + backups {
                guard let url = URL(string: address), BilibiliHosts.secure(url),
                      let host = url.host, PublicMediaHost.eligibleName(host),
                      seen.insert(url).inserted else { continue }
                urls.append(url)
            }
        }
        guard !urls.isEmpty else { throw LabelError("视频轨不可用：该分 P 未提供受支持的独立 AVC 轨。") }
        var lastError: Error = LabelError("独立视频轨不可用。")
        var downgrade: RedirectFailure?
        func reportedError(_ error: Error) -> Error {
            guard let downgrade else { return error }
            return LabelError("\(downgrade.message)\n备用轨：\(error.localizedDescription)")
        }
        for url in urls {
            guard let host = url.host, await Task.detached(operation: { PublicMediaHost.resolvesPublicly(host) }).value else {
                lastError = LabelError("独立视频轨的主机未解析到有效公网地址（\(url.host ?? "未知")）。")
                continue
            }
            try Task.checkCancellation()
            var download = request(url)
            download.setValue("https://www.bilibili.com/video/\(bvid)/", forHTTPHeaderField: "Referer")
            let redirects = BilibiliRedirects(download, publicMedia: true)
            let temporary: URL
            let response: URLResponse
            do { (temporary, response) = try await session.download(for: download, delegate: redirects) }
            catch {
                try Task.checkCancellation()
                if let failure = redirects.failure {
                    if failure.reason == RedirectFailure.Reason.insecureTransport { downgrade = failure }
                    else { lastError = LabelError("独立视频轨重定向：\(failure.message)") }
                    if failure.canTryBackup { continue }
                    throw reportedError(lastError)
                }
                if let error = error as? URLError,
                   [.secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                    .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .appTransportSecurityRequiresSecureConnection].contains(error.code) {
                    throw reportedError(networkFailure(error, stage: "独立视频轨"))
                }
                lastError = networkFailure(error, stage: "独立视频轨")
                continue
            }
            defer { try? FileManager.default.removeItem(at: temporary) }
            if let failure = redirects.finalFailure(for: response) {
                if failure.reason == RedirectFailure.Reason.insecureTransport { downgrade = failure }
                else { lastError = LabelError("独立视频轨重定向：\(failure.message)") }
                if failure.canTryBackup { continue }
                throw reportedError(lastError)
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            do { try check(response, stage: "独立视频轨下载") }
            catch {
                lastError = error
                if status == 404 || (500...599).contains(status) { continue }
                throw reportedError(error)
            }
            guard ["video/mp4", "application/mp4", "application/octet-stream"].contains(response.mimeType ?? "") else {
                throw reportedError(LabelError("视频轨格式错误：服务器未返回 MP4 视频轨。"))
            }
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: temporary, to: target)
            do {
                let asset = AVURLAsset(url: target)
                let video = try await asset.loadTracks(withMediaType: .video)
                let audio = try await asset.loadTracks(withMediaType: .audio)
                let playable = try await asset.load(.isPlayable)
                let protected = try await asset.load(.hasProtectedContent)
                guard video.count == 1, audio.isEmpty, playable, !protected else {
                    throw LabelError("响应需要是一条可解码的无音频公开视频轨。")
                }
            } catch {
                try? FileManager.default.removeItem(at: target)
                try Task.checkCancellation()
                lastError = LabelError("独立视频轨校验失败，服务器未返回可解码的无音频公开视频。")
                continue
            }
            return
        }
        if let downgrade, urls.count == 1 {
            throw LabelError("\(downgrade.message)\n播放 API 未提供其它符合条件的备用轨。")
        }
        throw reportedError(lastError)
    }
}

struct DecodedFrame {
    var image: UIImage
    var evidence: Evidence
    var cid: Int64?
}

enum FrameDecoder {
    static func decode(_ url: URL, at ms: Int64, cid: Int64?, videoOnly: Bool) async throws -> DecodedFrame {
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
        let seek = CMTime(value: ms, timescale: 1000)
        guard CMTimeCompare(seek, range.start) >= 0, CMTimeCompare(seek, range.end) < 0 else {
            throw LabelError("请求时间超出视频轨范围。请检查分 P 和完整片源。")
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.apertureMode = .encodedPixels
        let tolerance = CMTime(value: 25, timescale: 1000)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let decoded = try await withTaskCancellationHandler {
            try await generator.image(at: seek)
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }
        try Task.checkCancellation()
        let pts = decoded.actualTime
        guard pts.isNumeric, pts.epoch == 0, pts.timescale > 0, CMTimeCompare(pts, range.start) >= 0, CMTimeCompare(pts, range.end) < 0,
              abs(pts.seconds * 1000 - Double(ms)) <= 25.001 else {
            throw LabelError("附近没有可核实的帧（允许偏差 25 毫秒）。请调整时间戳。")
        }
        let width = decoded.image.width
        let height = decoded.image.height
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = bitmap.data else {
            throw LabelError("无法校验原帧像素。")
        }
        bitmap.draw(decoded.image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let digest = SHA256.hash(data: Data(bytes: pixels, count: width * height * 4))
            .map { String(format: "%02x", $0) }.joined()
        return DecodedFrame(image: UIImage(cgImage: decoded.image),
                            evidence: Evidence(value: pts.value, timescale: pts.timescale,
                                               width: width, height: height, pixel_sha256: digest),
                            cid: cid)
    }
}
