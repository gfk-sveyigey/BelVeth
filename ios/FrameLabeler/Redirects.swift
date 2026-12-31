import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum BilibiliHosts {
    static let pages: Set<String> = ["b23.tv", "www.bilibili.com", "m.bilibili.com", "bilibili.com", "api.bilibili.com"]

    static func video(_ host: String) -> Bool {
        host.hasSuffix(".bilivideo.com") || host.hasSuffix(".bilivideo.cn") ||
            host == "upos-hz-mirrorakam.akamaized.net"
    }

    static func secure(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil &&
            (url.port == nil || url.port == 443) && url.host != nil
    }
}

struct RedirectFailure: Error, Equatable {
    enum Reason: Equatable { case access, untrusted, unavailable, loop, unverifiedMirror }
    let reason: Reason
    let status: Int
    let origin: String
    let destination: String

    var canTryBackup: Bool { reason == .unavailable || reason == .loop || reason == .unverifiedMirror }

    var message: String {
        let summary: String
        switch reason {
        case .access: summary = "服务要求登录、验证或访问授权"
        case .untrusted: summary = "目标不符合 HTTPS 或可信站点要求"
        case .unavailable: summary = "没有可用的重定向目标"
        case .loop: summary = "重定向循环或超过跳转次数"
        case .unverifiedMirror: summary = "无法确认该镜像的公开 HTTPS 视频响应，将尝试播放 API 提供的备用轨"
        }
        return "HTTP \(status) · \(summary)\n来源主机 \(origin)\n目标主机 \(destination)"
    }
}

// A fresh delegate belongs to one URLSession task, with no shared redirect state.
final class BilibiliRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let original: URLRequest
    private let lock = NSLock()
    private var visited: Set<URL>
    private var rejection: RedirectFailure?
    private static let statuses = [301, 302, 303, 307, 308]

    init(_ original: URLRequest) {
        self.original = original
        visited = Set(original.url.map { [Self.identity($0)] } ?? [])
    }

    private static func identity(_ url: URL) -> URL {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        parts?.fragment = nil
        if parts?.port == 443 { parts?.port = nil }
        return parts?.url ?? url
    }

    var failure: RedirectFailure? {
        lock.lock()
        defer { lock.unlock() }
        return rejection
    }

    func redirected(from response: HTTPURLResponse, proposed: URL?) -> URLRequest? {
        lock.lock()
        defer { lock.unlock() }
        let origin = response.url?.host ?? "未知"
        let destination = proposed?.host ?? "无目标"
        func reject(_ reason: RedirectFailure.Reason) -> URLRequest? {
            rejection = RedirectFailure(reason: reason, status: response.statusCode, origin: origin, destination: destination)
            return nil
        }
        guard Self.statuses.contains(response.statusCode), let start = original.url?.host,
              let proposed, let host = proposed.host else { return reject(.unavailable) }
        let accessPaths = Set(["login", "signin", "sign-in", "passport", "captcha", "verify", "challenge"])
        if host == "passport.bilibili.com" ||
            proposed.pathComponents.contains(where: { accessPaths.contains($0.lowercased()) }) {
            return reject(.access)
        }
        // This reported hop has not been verified as a media endpoint. Do not request it.
        // A fresh API-issued alternate stays within the original public playback contract.
        if response.statusCode == 302, start == "upos-sz-mirrorhw.bilivideo.com", origin == start,
           host == "sd15.huatongcloud.com", proposed.user == nil, proposed.password == nil,
           proposed.fragment == nil,
           (BilibiliHosts.secure(proposed) || (proposed.scheme == "http" && (proposed.port == nil || proposed.port == 80))) {
            return reject(.unverifiedMirror)
        }
        guard BilibiliHosts.secure(proposed), proposed.fragment == nil else { return reject(.untrusted) }

        let allowed: Bool
        if start == "b23.tv" {
            allowed = BilibiliHosts.pages.contains(host)
        } else if BilibiliHosts.video(start) {
            // Media redirects remain on the same approved video CDN set.
            allowed = BilibiliHosts.video(host)
        } else {
            allowed = start == host
        }
        guard allowed else { return reject(.untrusted) }
        guard visited.count < 6, visited.insert(Self.identity(proposed)).inserted else { return reject(.loop) }

        var next = URLRequest(url: proposed, cachePolicy: original.cachePolicy, timeoutInterval: original.timeoutInterval)
        next.httpMethod = original.httpMethod
        next.httpShouldHandleCookies = false
        for header in ["User-Agent", "Referer", "Range"] {
            next.setValue(original.value(forHTTPHeaderField: header), forHTTPHeaderField: header)
        }
        return next
    }

    func finalFailure(for response: URLResponse) -> RedirectFailure? {
        if let failure { return failure }
        guard let http = response as? HTTPURLResponse, Self.statuses.contains(http.statusCode) else { return nil }
        let url = http.value(forHTTPHeaderField: "Location").flatMap {
            URL(string: $0, relativeTo: http.url)?.absoluteURL
        }
        _ = redirected(from: http, proposed: url)
        return failure ?? RedirectFailure(reason: .unavailable, status: http.statusCode,
                                          origin: http.url?.host ?? "未知", destination: url?.host ?? "无目标")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(redirected(from: response, proposed: request.url))
    }

    #if canImport(Darwin)
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod
        completionHandler(method == NSURLAuthenticationMethodServerTrust ? .performDefaultHandling : .rejectProtectionSpace, nil)
    }
    #endif
}
