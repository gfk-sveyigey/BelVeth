import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation
import UIKit

final class Bilibili: NSObject, URLSessionTaskDelegate {
    private let pageHosts: Set<String> = ["b23.tv", "www.bilibili.com", "m.bilibili.com", "bilibili.com", "api.bilibili.com"]
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 35
        configuration.timeoutIntervalForResource = 900
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    private static func videoHost(_ host: String) -> Bool {
        host.hasSuffix(".bilivideo.com") || host.hasSuffix(".bilivideo.cn")
    }

    private func valid(_ url: URL, allowsHost: (String) -> Bool) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil &&
            (url.port == nil || url.port == 443) && url.host.map(allowsHost) == true
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let start = task.originalRequest?.url?.host, let end = request.url else {
            completionHandler(nil)
            return
        }
        let allowed = valid(end) { host in
            start == "b23.tv" ? self.pageHosts.contains(host) :
                (Self.videoHost(start) ? Self.videoHost(host) : start == host)
        }
        completionHandler(allowed ? request : nil)
    }

    private func request(_ url: URL, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Version/17.0 Mobile Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        return request
    }

    private func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw LabelError("B站请求失败（HTTP \(status)）。请检查链接、访问权限，或导入授权视频。")
        }
    }

    func resolve(_ input: String, part override: Int?) async throws -> Clip {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawURL = input.hasPrefix("BV") ? "https://www.bilibili.com/video/\(input)" : input
        guard var url = URL(string: rawURL), valid(url, allowsHost: { pageHosts.contains($0) }) else {
            throw LabelError("请输入 B站 HTTPS 视频链接、b23.tv 短链接或 BV 号。")
        }
        if url.host == "b23.tv" {
            let (_, response) = try await session.data(for: request(url, method: "HEAD"))
            try check(response)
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
        let (data, response) = try await session.data(for: request(url))
        try check(response)
        let envelope = try JSONDecoder().decode(Envelope<Payload>.self, from: data)
        guard envelope.code == 0, let payload = envelope.data else {
            throw LabelError("B站未提供公开数据（代码 \(envelope.code)）。请核对权限或导入授权视频。")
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
        let url = tracks.compactMap { URL(string: $0.baseUrl ?? $0.base_url ?? "") }
            .first { valid($0, allowsHost: Self.videoHost) }
        guard let url else { throw LabelError("该分 P 未提供可用的独立 AVC 视频轨。请导入授权视频。") }
        let (temporary, response) = try await session.download(for: request(url))
        defer { try? FileManager.default.removeItem(at: temporary) }
        try check(response)
        guard ["video/mp4", "application/octet-stream"].contains(response.mimeType ?? "") else {
            throw LabelError("服务器返回的内容不是预期的视频轨。")
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: temporary, to: target)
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
