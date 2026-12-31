import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum VerifyRedirects {
    static func run() async throws {
        let start = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/track.m4s?token=original")!
        var request = URLRequest(url: start)
        request.httpMethod = "GET"
        request.setValue("bytes=10-99", forHTTPHeaderField: "Range")
        request.setValue("test-agent", forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/video/BV1MZ2zzZEmz/", forHTTPHeaderField: "Referer")
        request.setValue("example", forHTTPHeaderField: "Authorization")
        request.setValue("example", forHTTPHeaderField: "Cookie")
        let hostCheck: @Sendable (String) -> MediaDNS = { $0 == "private-dns.example.org" ? .nonPublic : .publicIPv4 }
        func media(_ source: URLRequest = request) -> BilibiliRedirects {
            BilibiliRedirects(source, publicMedia: true, resolvePublic: hostCheck)
        }
        func response(_ source: URL, _ target: String) -> HTTPURLResponse {
            HTTPURLResponse(url: source, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": target])!
        }

        let allowed = media()
        let publicDestinations = [
            "https://new-cdn.example.org/track.m4s?token=alternate",
            "https://sd15.huatongcloud.com/track.m4s?token=alternate",
            "https://upos-hz-mirrorakam.akamaized.net/track.m4s"
        ]
        for target in publicDestinations {
            let next = allowed.redirected(from: response(start, target), proposed: URL(string: target))
            try Verify.require(next?.url?.absoluteString == target && next?.httpMethod == "GET", "Public HTTPS 302 was rejected.")
            for header in ["Range", "User-Agent", "Referer"] {
                try Verify.require(next?.value(forHTTPHeaderField: header) == request.value(forHTTPHeaderField: header),
                                   "Redirect lost \(header).")
            }
            try Verify.require(next?.value(forHTTPHeaderField: "Authorization") == nil &&
                               next?.value(forHTTPHeaderField: "Cookie") == nil, "Redirect carried credentials.")
        }
        try Verify.require(allowed.redirected(from: response(start, start.absoluteString), proposed: start) == nil &&
                           allowed.failure?.reason == .loop, "Repeated URL was not rejected.")
        let blocked: [(String, RedirectFailure.Reason)] = [
            ("http://sd15.huatongcloud.com/track.m4s?token=hidden", .insecureTransport),
            ("https://passport.bilibili.com/login", .access),
            ("https://new-cdn.example.org/verify", .access),
            ("https://private-dns.example.org/media", .dns(.nonPublic)),
            ("https://127.0.0.1/track.m4s", .untrusted),
            ("https://[::1]/track.m4s", .untrusted),
            ("https://file.local/track.m4s", .untrusted),
            ("https://new-cdn.example.org:444/track.m4s", .untrusted),
            ("ftp://new-cdn.example.org/track.m4s", .untrusted),
            ("https://person:secret@new-cdn.example.org/track.m4s", .untrusted),
        ]
        for (target, reason) in blocked {
            let policy = media()
            let reply = response(start, target)
            try Verify.require(policy.redirected(from: reply, proposed: URL(string: target)) == nil &&
                               policy.failure?.reason == reason &&
                               policy.failure?.canTryBackup == (reason == .insecureTransport || reason == .dns(.nonPublic)),
                               "Unsafe, non-public or access-related redirect was not stopped.")
            let diagnostic = policy.finalFailure(for: reply)?.message ?? ""
            try Verify.require(diagnostic.contains("HTTP 302") && diagnostic.contains(start.host!) &&
                               !diagnostic.contains("token=") && !diagnostic.contains("secret"),
                               "Redirect report omitted status or disclosed signed material.")
        }
        let api = URL(string: "https://api.bilibili.com/x/player/playurl")!
        let page = URL(string: "https://b23.tv/demo")!
        let candidate = publicDestinations[0]
        for source in [api, page] {
            let nonMedia = BilibiliRedirects(URLRequest(url: source))
            try Verify.require(nonMedia.redirected(from: response(source, candidate), proposed: URL(string: candidate)) == nil,
                               "The media redirect rules leaked into an API or page request.")
        }

        let rangeBound = media()
        for hop in 1...6 {
            let target = "https://new-cdn.example.org/media?hop=\(hop)"
            try Verify.require((rangeBound.redirected(from: response(start, target), proposed: URL(string: target)) != nil) == (hop <= 5),
                               "The redirect hop limit was incorrect.")
        }
        for address: [UInt8] in [[127,0,0,1], [10,0,0,1], [192,168,1,1], [169,254,2,1], [172,16,3,4],
                                   [100,64,0,1], [0xfd] + Array(repeating: 0, count: 15),
                                   Array(repeating: 0, count: 10) + [255,255,127,0,0,1]] {
            try Verify.require(!PublicMediaHost.publicAddress(address), "Non-public DNS answer was accepted.")
        }
        try Verify.require(PublicMediaHost.publicAddress([1,1,1,1]) &&
                           PublicMediaHost.publicAddress([0x26,0x06] + Array(repeating: 0, count: 13) + [1]),
                           "Global DNS answers were rejected.")
        let nat64: [UInt8] = [0, 0x64, 255, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0]
        let privateNat64 = nat64 + [10, 0, 0, 1]
        let publicNat64 = nat64 + [39, 136, 118, 75]
        let publicIPv4: [UInt8] = [39, 136, 118, 75]
        try Verify.require(PublicMediaHost.classify([publicNat64]) == .publicIPv6 &&
                           PublicMediaHost.classify([privateNat64]) == .nonPublic &&
                           PublicMediaHost.classify([publicIPv4, publicNat64]) == .publicDualStack &&
                           PublicMediaHost.classify([publicIPv4, privateNat64]) == .mixedAddresses &&
                           PublicMediaHost.classify([]) == .noRecords, "DNS64 and mixed DNS answers were misclassified.")

        let backup = URL(string: "https://backup.example.org/stream.m4s?token=hidden")!
        var lookups = [String]()
        var fetched = [URL]()
        var refreshes = 0
        try await MediaCandidateSearch.run(published: {
            refreshes += 1
            return [start, backup]
        }, lookup: { host in
            lookups.append(host)
            return host == start.host! ? .timedOut : .publicIPv6
        }, download: { fetched.append($0) })
        try Verify.require(lookups == [start.host!, backup.host!] && fetched == [backup] && refreshes == 1,
                           "DNS timeout prevented trying the advertised backup.")

        refreshes = 0
        fetched = []
        try await MediaCandidateSearch.run(published: {
            refreshes += 1
            return refreshes == 1 ? [start] : [backup]
        }, lookup: { host in
            host == start.host! ? .noRecords : .publicIPv4
        }, download: { fetched.append($0) })
        try Verify.require(fetched == [backup] && refreshes == 2, "Refresh did not use the newly advertised video.")

        refreshes = 0
        do {
            try await MediaCandidateSearch.run(published: {
                refreshes += 1
                return [start, backup]
            }, lookup: { host in
                host == start.host! ? .noRecords : .nonPublic
            }, download: { _ in throw LabelError("DNS failures must not start a request.") })
            throw LabelError("All rejected DNS candidates unexpectedly succeeded.")
        } catch {
            let message = error.localizedDescription
            try Verify.require(refreshes == 2 && message.contains(start.host!) && message.contains(backup.host!) &&
                               message.contains(MediaDNS.noRecords.description) && message.contains(MediaDNS.nonPublic.description) &&
                               !message.contains("token="), "Exhausted DNS candidates lost reasons or refreshed more than once.")
        }
        print("Media DNS: public IPv4/IPv6 and public DNS64 accepted; private/mixed denied; primary timeout, fallback and one refresh verified.")
        print("302: public HTTPS media including Huatong, HTTP fallback, public DNS checks, credentials stripped, page/API restrictions unchanged.")
    }
}
