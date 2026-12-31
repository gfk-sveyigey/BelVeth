import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum BilibiliHosts {
    static let pages: Set<String> = ["b23.tv", "www.bilibili.com", "m.bilibili.com", "bilibili.com", "api.bilibili.com"]

    static func secure(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil &&
            (url.port == nil || url.port == 443) && url.host != nil
    }
}

enum PublicMediaHost {
    static func eligibleName(_ host: String) -> Bool {
        let name = host.lowercased()
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, name.count <= 253, let top = labels.last,
              top.utf8.contains(where: { (97...122).contains($0) }),
              !["localhost", "local", "internal", "localdomain", "lan", "home", "invalid", "test"].contains(String(top)) else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-" &&
                label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
    }

    static func publicAddress(_ bytes: [UInt8]) -> Bool {
        switch bytes.count {
        case 4:
            let a = bytes[0], b = bytes[1], c = bytes[2]
            if [0, 10, 127].contains(a) || a >= 224 { return false }
            if a == 100 && (64...127).contains(b) { return false }
            if a == 169 && b == 254 || a == 172 && (16...31).contains(b) { return false }
            if a == 192 && (b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99)) { return false }
            if a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100)) { return false }
            return !(a == 203 && b == 0 && c == 113)
        case 16:
            // Global unicast only. This excludes mapped IPv4, ULA, link-local, multicast and NAT64.
            return (bytes[0] & 0xe0) == 0x20 &&
                !(bytes[0] == 0x20 && bytes[1] == 0x01 && (bytes[2] < 0x02 || (bytes[2] == 0x0d && bytes[3] == 0xb8))) &&
                !(bytes[0] == 0x20 && bytes[1] == 0x02) &&
                !(bytes[0] == 0x3f && bytes[1] == 0xff)
        default:
            return false
        }
    }

    static func resolvesPublicly(_ host: String) -> Bool {
        guard eligibleName(host) else { return false }
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return false }
        defer { freeaddrinfo(first) }
        var entry: UnsafeMutablePointer<addrinfo>? = first
        while let current = entry {
            let address = current.pointee
            guard let pointer = address.ai_addr else { return false }
            let allowed: Bool
            switch address.ai_family {
            case AF_INET:
                let ip = UnsafeRawPointer(pointer).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                allowed = withUnsafeBytes(of: ip) { publicAddress(Array($0)) }
            case AF_INET6:
                let ip = UnsafeRawPointer(pointer).assumingMemoryBound(to: sockaddr_in6.self).pointee.sin6_addr
                allowed = withUnsafeBytes(of: ip) { publicAddress(Array($0)) }
            default:
                return false
            }
            guard allowed else { return false }
            entry = address.ai_next
        }
        return true
    }
}

struct RedirectFailure: Error, Equatable {
    enum Reason: Equatable { case access, untrusted, unavailable, loop, insecureTransport }
    let reason: Reason
    let status: Int
    let origin: String
    let destination: String

    var canTryBackup: Bool { reason == .unavailable || reason == .loop || reason == .insecureTransport }

    var message: String {
        let summary: String
        switch reason {
        case .access: summary = "服务要求登录、验证或访问授权"
        case .untrusted: summary = "目标不符合 HTTPS 或可信站点要求"
        case .unavailable: summary = "没有可用的重定向目标"
        case .loop: summary = "重定向循环或超过跳转次数"
        case .insecureTransport: summary = "视频轨跳转到 HTTP，已拦截，将尝试播放 API 提供的 HTTPS 备用轨"
        }
        return "HTTP \(status) · \(summary)\n来源主机 \(origin)\n目标主机 \(destination)"
    }
}

// A fresh delegate belongs to one URLSession task, with no shared redirect state.
final class BilibiliRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let original: URLRequest
    private let lock = NSLock()
    private let publicMedia: Bool
    private let resolvePublic: @Sendable (String) -> Bool
    private var visited: Set<URL>
    private var rejection: RedirectFailure?
    private static let statuses = [301, 302, 303, 307, 308]

    init(_ original: URLRequest, publicMedia: Bool = false,
         resolvePublic: @escaping @Sendable (String) -> Bool = { PublicMediaHost.resolvesPublicly($0) }) {
        self.original = original
        self.publicMedia = publicMedia
        self.resolvePublic = resolvePublic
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
        if publicMedia, proposed.scheme == "http", proposed.user == nil, proposed.password == nil,
           proposed.fragment == nil, proposed.port == nil || proposed.port == 80,
           PublicMediaHost.eligibleName(host) {
            return reject(.insecureTransport)
        }
        guard BilibiliHosts.secure(proposed), proposed.fragment == nil else { return reject(.untrusted) }

        let allowed: Bool
        if publicMedia {
            allowed = PublicMediaHost.eligibleName(host) && resolvePublic(host)
        } else if start == "b23.tv" {
            allowed = BilibiliHosts.pages.contains(host)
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
