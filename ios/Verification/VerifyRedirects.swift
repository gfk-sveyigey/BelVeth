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
        let hw = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/track.m4s?token=one")!
        let target = "sd15.huatongcloud.com"
        for scheme in ["http", "https"] {
            let redirected = URL(string: "\(scheme)://\(target)/track.m4s?signature=private")!
            let reported = HTTPURLResponse(url: hw, statusCode: 302, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": redirected.absoluteString])!
            let policy = BilibiliRedirects(URLRequest(url: hw))
            try Verify.require(policy.redirected(from: reported, proposed: redirected) == nil &&
                               policy.failure?.reason == .unverifiedMirror && policy.failure?.canTryBackup == true,
                               "Reported mirror must not be contacted; use an API-provided alternate.")
            let final = BilibiliRedirects(URLRequest(url: hw)).finalFailure(for: reported)
            try Verify.require(final == policy.failure && final?.message.contains(target) == true &&
                               final?.message.contains("signature") == false,
                               "Final 302 did not preserve safe diagnostics and backup classification.")
            let fromOtherOrigin = BilibiliRedirects(request)
            let foreign = HTTPURLResponse(url: primary, statusCode: 302, httpVersion: "HTTP/1.1",
                                          headerFields: ["Location": redirected.absoluteString])!
            try Verify.require(fromOtherOrigin.redirected(from: foreign, proposed: redirected) == nil &&
                               fromOtherOrigin.failure?.canTryBackup == false,
                               "An unverified mirror request from an unrelated source was treated as a mirror failure.")
        }
        let fakeTargets = [
            "ftp://sd15.huatongcloud.com/track.m4s",
            "https://sd15.huatongcloud.com:444/track.m4s",
            "https://sd15.huatongcloud.com.example.org/track.m4s",
            "https://127.0.0.1/track.m4s",
            "https://sd15.huatongcloud.com/login"
        ]
        let hwResponse = HTTPURLResponse(url: hw, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: nil)!
        for fake in fakeTargets {
            let policy = BilibiliRedirects(URLRequest(url: hw))
            try Verify.require(policy.redirected(from: hwResponse, proposed: URL(string: fake)) == nil &&
                               policy.failure?.canTryBackup == false,
                               "Invalid scheme, private destination, lookalike or login was accepted.")
        }
        print("302: CDN accepted, approved headers retained, credentials removed, permission and unsafe destinations rejected, loops bounded; unverified Huatong endpoint is never contacted and uses API alternate only.")
    }
}
