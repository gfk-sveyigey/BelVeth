import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum VerifyRedirects {
    static func run() throws {
        let primary = URL(string: "https://upos-sz-mirrorcosov.bilivideo.com/track.m4s?token=example")!
        let mirror = URL(string: "https://upos-hz-mirrorakam.akamaized.net/track.m4s?token=alternate")!
        let response = HTTPURLResponse(url: primary, statusCode: 302, httpVersion: "HTTP/1.1",
                                       headerFields: ["Location": mirror.absoluteString])!
        var request = URLRequest(url: primary)
        request.httpMethod = "GET"
        request.setValue("bytes=10-99", forHTTPHeaderField: "Range")
        request.setValue("test-agent", forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/video/BV1MZ2zzZEmz/", forHTTPHeaderField: "Referer")
        request.setValue("example", forHTTPHeaderField: "Authorization")
        request.setValue("example", forHTTPHeaderField: "Cookie")
        let allowed = BilibiliRedirects(request)
        let next = allowed.redirected(from: response, proposed: mirror)
        try Verify.require(next?.url == mirror && next?.httpMethod == "GET", "Public mirror 302 was rejected.")
        for header in ["Range", "User-Agent", "Referer"] {
            try Verify.require(next?.value(forHTTPHeaderField: header) == request.value(forHTTPHeaderField: header),
                               "Redirect lost \(header).")
        }
        try Verify.require(next?.value(forHTTPHeaderField: "Authorization") == nil &&
                           next?.value(forHTTPHeaderField: "Cookie") == nil, "Redirect carried credentials.")

        try Verify.require(allowed.redirected(from: response, proposed: primary) == nil &&
                           allowed.failure?.reason == .loop && allowed.failure?.canTryBackup == true,
                           "Redirect loop should stop this mirror and allow backup.")
        let rejections: [(String, RedirectFailure.Reason)] = [
            ("https://passport.bilibili.com/login", .access),
            ("https://upos-sz-mirrorcosov.bilivideo.com/verify", .access),
            ("http://upos-sz-mirrorcosov.bilivideo.com/track.m4s", .untrusted),
            ("https://another.akamaized.net/track.m4s", .untrusted),
            ("https://upos-hz-mirrorakam.akamaized.net.example.org/track.m4s?token=hidden", .untrusted),
            ("https://bilivideo.com.example.org/track.m4s", .untrusted),
            ("https://fakebilivideo.com/track.m4s", .untrusted),
            ("https://upos-sz-mirrorcosov.bilivideo.com:444/track.m4s", .untrusted),
            ("https://person:secret@upos-sz-mirrorcosov.bilivideo.com/track.m4s", .untrusted)
        ]
        for (target, reason) in rejections {
            let policy = BilibiliRedirects(request)
            try Verify.require(policy.redirected(from: response, proposed: URL(string: target)) == nil &&
                               policy.failure?.reason == reason && policy.failure?.canTryBackup == false,
                               "Unsafe or access-related redirect was not stopped.")
            try Verify.require(policy.failure?.message.contains("token=") == false &&
                               policy.failure?.message.contains("secret") == false,
                               "Redirect report exposed query or credentials.")
        }
        let unknown = BilibiliRedirects(request)
        _ = unknown.redirected(from: response, proposed: URL(string: "https://invalid.example/track.m4s?token=hidden"))
        let diagnostic = unknown.failure?.message ?? ""
        try Verify.require(diagnostic.contains("HTTP 302") && diagnostic.contains(primary.host!) &&
                           diagnostic.contains("invalid.example") && !diagnostic.contains("track.m4s"),
                           "Diagnostic omitted hosts/status or disclosed a signed path.")
        let reverseResponse = HTTPURLResponse(url: mirror, statusCode: 302, httpVersion: "HTTP/1.1",
                                              headerFields: ["Location": primary.absoluteString])!
        let reverse = BilibiliRedirects(URLRequest(url: mirror))
        try Verify.require(reverse.redirected(from: reverseResponse, proposed: primary)?.url == primary,
                           "Confirmed CDN cross-domain redirect did not work in reverse.")
        let missing = BilibiliRedirects(request)
        try Verify.require(missing.redirected(from: response, proposed: nil) == nil &&
                           missing.failure?.canTryBackup == true, "Missing location blocked backup.")
        let bounded = BilibiliRedirects(request)
        for hop in 1...6 {
            let candidate = URL(string: "https://upos-sz-mirrorcosov.bilivideo.com/track.m4s?hop=\(hop)")!
            try Verify.require((bounded.redirected(from: response, proposed: candidate) != nil) == (hop <= 5),
                               "Redirect hop limit was incorrect.")
        }
        print("302: CDN accepted, approved headers retained, credentials removed, permission and unsafe destinations rejected, loops bounded.")
    }
}
