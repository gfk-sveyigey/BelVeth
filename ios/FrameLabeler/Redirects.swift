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

enum MediaDNS: Equatable, Sendable {
    case publicIPv4, publicIPv6, publicDualStack, noRecords, timedOut, temporaryFailure, nonPublic, mixedAddresses, failed

    var usable: Bool { self == .publicIPv4 || self == .publicIPv6 || self == .publicDualStack }
    var description: String {
        switch self {
        case .publicIPv4: "有效公网 IPv4"
        case .publicIPv6: "有效公网 IPv6"
        case .publicDualStack: "有效公网 IPv4 和 IPv6"
        case .noRecords: "没有 A/AAAA 地址记录"
        case .timedOut: "DNS 查询超时"
        case .temporaryFailure: "DNS 暂时无法解析"
        case .nonPublic: "DNS 只返回非公网地址"
        case .mixedAddresses: "DNS 同时返回公网与非公网地址，已拒绝"
        case .failed: "DNS 查询失败"
        }
    }
}

enum MediaCandidateFailure: Error {
    case retry(String)
}

enum MediaCandidateSearch {
    static func run(
        published: () async throws -> [URL],
        lookup: (String) async -> MediaDNS,
        download: (URL) async throws -> Void
    ) async throws {
        var failures = [String]()
        func add(_ message: String) {
            if !failures.contains(message) { failures.append(message) }
        }
        for round in 0...1 {
            try Task.checkCancellation()
            let urls: [URL]
            do { urls = try await published() }
            catch {
                try Task.checkCancellation()
                if round == 0 { throw error }
                add("刷新公开播放信息失败：\(error.localizedDescription)")
                break
            }
            if urls.isEmpty { add("播放 API 未提供合格的独立 AVC 轨。") }
            var answers = [String: MediaDNS]()
            for url in urls {
                try Task.checkCancellation()
                guard let host = url.host else { continue }
                let dns: MediaDNS
                if let previous = answers[host] {
                    dns = previous
                } else {
                    dns = await lookup(host)
                    answers[host] = dns
                }
                try Task.checkCancellation()
                guard dns.usable else {
                    add("\(host)：\(dns.description)")
                    continue
                }
                do {
                    try await download(url)
                    return
                } catch MediaCandidateFailure.retry(let message) {
                    add(message)
                }
            }
        }
        throw LabelError((["独立视频轨不可用。已尝试公布的候选轨。"] + failures).joined(separator: "\n"))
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
            // RFC 6052 well-known DNS64 prefix and mapped IPv4 are valid only for public embedded IPv4.
            let dns64: [UInt8] = [0x00, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0]
            let mapped = [UInt8](repeating: 0, count: 10) + [255, 255]
            if bytes.starts(with: dns64) || bytes.starts(with: mapped) {
                return publicAddress(Array(bytes.suffix(4)))
            }
            // Other addresses must be global IPv6 unicast.
            return (bytes[0] & 0xe0) == 0x20 &&
                !(bytes[0] == 0x20 && bytes[1] == 0x01 && (bytes[2] < 0x02 || (bytes[2] == 0x0d && bytes[3] == 0xb8))) &&
                !(bytes[0] == 0x20 && bytes[1] == 0x02) &&
                !(bytes[0] == 0x3f && bytes[1] == 0xff)
        default:
            return false
        }
    }

    static func classify(_ addresses: [[UInt8]]) -> MediaDNS {
        guard !addresses.isEmpty else { return .noRecords }
        let allowed = addresses.filter(publicAddress)
        guard !allowed.isEmpty else { return .nonPublic }
        guard allowed.count == addresses.count else { return .mixedAddresses }
        let hasV4 = allowed.contains { $0.count == 4 }
        let hasV6 = allowed.contains { $0.count == 16 }
        return hasV4 && hasV6 ? .publicDualStack : (hasV4 ? .publicIPv4 : .publicIPv6)
    }

    private final class Lookup: @unchecked Sendable {
        private let lock = NSLock()
        private var result: MediaDNS = .failed

        func store(_ value: MediaDNS) {
            lock.lock()
            result = value
            lock.unlock()
        }

        func read() -> MediaDNS {
            lock.lock()
            defer { lock.unlock() }
            return result
        }
    }

    static func resolve(_ host: String) -> MediaDNS {
        guard eligibleName(host) else { return .nonPublic }
        let done = DispatchSemaphore(value: 0)
        let lookup = Lookup()
        DispatchQueue.global(qos: .utility).async {
            lookup.store(systemResolve(host))
            done.signal()
        }
        guard done.wait(timeout: .now() + 5) == .success else { return .timedOut }
        return lookup.read()
    }

    private static func systemResolve(_ host: String) -> MediaDNS {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        var result: UnsafeMutablePointer<addrinfo>?
        let error = getaddrinfo(host, nil, &hints, &result)
        if error == EAI_NONAME { return .noRecords }
        #if canImport(Darwin)
        if error == EAI_NODATA { return .noRecords }
        #endif
        if error == EAI_AGAIN { return .temporaryFailure }
        guard error == 0 else { return .failed }
        guard let first = result else { return .noRecords }
        defer { freeaddrinfo(first) }
        var addresses = [[UInt8]]()
        var entry: UnsafeMutablePointer<addrinfo>? = first
        while let current = entry {
            let address = current.pointee
            if let pointer = address.ai_addr {
                switch address.ai_family {
                case AF_INET:
                    let ip = UnsafeRawPointer(pointer).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                    addresses.append(withUnsafeBytes(of: ip) { Array($0) })
                case AF_INET6:
                    let ip = UnsafeRawPointer(pointer).assumingMemoryBound(to: sockaddr_in6.self).pointee.sin6_addr
                    addresses.append(withUnsafeBytes(of: ip) { Array($0) })
                default: break
                }
            }
            entry = address.ai_next
        }
        return classify(addresses)
    }
}

struct RedirectFailure: Error, Equatable {
    enum Reason: Equatable { case access, untrusted, unavailable, loop, insecureTransport, dns(MediaDNS) }
    let reason: Reason
    let status: Int
    let origin: String
    let destination: String

    var canTryBackup: Bool {
        switch reason {
        case .unavailable, .loop, .insecureTransport, .dns: true
        default: false
        }
    }

    var message: String {
        let summary: String
        switch reason {
        case .access: summary = "服务要求登录、验证或访问授权"
        case .untrusted: summary = "目标不符合 HTTPS 或可信站点要求"
        case .unavailable: summary = "没有可用的重定向目标"
        case .dns(let result): summary = result.description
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
    private let resolvePublic: @Sendable (String) -> MediaDNS
    private var visited: Set<URL>
    private var rejection: RedirectFailure?
    private static let statuses = [301, 302, 303, 307, 308]

    init(_ original: URLRequest, publicMedia: Bool = false,
         resolvePublic: @escaping @Sendable (String) -> MediaDNS = { PublicMediaHost.resolve($0) }) {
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
            guard PublicMediaHost.eligibleName(host) else { return reject(.untrusted) }
            let result = resolvePublic(host)
            guard result.usable else { return reject(.dns(result)) }
            allowed = true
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
