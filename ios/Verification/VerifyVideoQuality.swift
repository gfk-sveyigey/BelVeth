import Foundation

enum VerifyVideoQuality {
    static func run() throws {
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw LabelError(message) } }
        func track(_ name: String, _ width: Int?, _ height: Int?, codec: String = "avc1.64001f") -> [String: Any] {
            var t: [String: Any] = ["base_url":"https://media.example.org/\(name).mp4", "mime_type":"video/mp4", "codecs":codec,
                                    "backup_url":["https://backup.example.org/\(name).mp4"]]
            if let width { t["width"] = width }; if let height { t["height"] = height }
            return t
        }
        func play(_ tracks: [[String: Any]]) throws -> BilibiliVideoQuality.PlayInfo {
            // Intentionally claim 1080p at envelope level, as a downgraded response may do.
            let data = try JSONSerialization.data(withJSONObject: ["quality":80,"dash":["video":tracks]])
            return try JSONDecoder().decode(BilibiliVideoQuality.PlayInfo.self, from: data)
        }
        let good = try play([track("480",852,480),track("720",1280,720),track("1080",1920,1080),track("hevc",3840,2160,codec:"hev1.1.6.L120")])
        let selected = try BilibiliVideoQuality.candidates(in: good)
        try require(selected.map(\.lastPathComponent) == ["1080.mp4","1080.mp4","720.mp4","720.mp4"], "Selection accepted low quality or incompatible codecs, or lost eligible backups.")
        for (tracks, explanation) in [([track("360",640,360),track("480",852,480)],"低于 720p"),
                                       ([track("missing",nil,720)],"缺少"),
                                       ([track("zero",1280,0)],"缺少"),
                                       ([track("hevc",1280,720,codec:"hev1.1.6")],"独立 AVC") ] {
            do {
                _ = try BilibiliVideoQuality.candidates(in: play(tracks))
                throw LabelError("A low/unknown quality response was silently accepted.")
            } catch {
                try require(error.localizedDescription.contains(explanation) && error.localizedDescription.contains("正常访问权限"),
                            "Quality rejection lacks its actual reason or a permission-respecting next step.")
            }
        }
        let fallback = try play([track("1080",1920,1080), track("480",852,480)])
        try require(try BilibiliVideoQuality.candidates(in: fallback).allSatisfy { !$0.lastPathComponent.contains("480") }, "A failed high-quality track could fall back to low quality.")
        let hd = VideoDimensions(width: 1280, height: 720), low = VideoDimensions(width: 852, height: 480)
        try require(BilibiliVideoQuality.reusable(dimensions: hd, policy: 1), "Verified 720p cache was rejected.")
        try require(!BilibiliVideoQuality.reusable(dimensions: low, policy: 1) &&
                    !BilibiliVideoQuality.reusable(dimensions: hd, policy: nil) &&
                    !BilibiliVideoQuality.reusable(dimensions: nil, policy: nil), "A low or unverified old cache met the new policy.")
        var old = VideoDownload(clip: Clip(bvid:"BV1MZ2zzZEmz",cid:44905204107,part:1),taskIDs:["old"])
        old.filename = "retained-old.mp4"; old.phase = .ready
        let decoded = try JSONDecoder().decode(VideoDownload.self, from: JSONEncoder().encode(old))
        try require(decoded.filename == old.filename && !decoded.meetsVideoQuality && decoded.taskIDs == ["old"], "Legacy cache was upgraded implicitly or its owner/file was lost.")
        old.verifiedDimensions = low; old.verifiedQualityPolicy = 1
        try require(!old.meetsVideoQuality, "480p cache passed.")
        old.verifiedDimensions = hd
        try require(old.meetsVideoQuality, "A genuinely verified cache cannot be reused.")
        do { try BilibiliVideoQuality.require(low); throw LabelError("Downloaded 480p media was accepted.") }
        catch { try require(error.localizedDescription.contains("852 × 480"), "Actual low dimensions were not reported.") }
        print("Synthetic quality responses: >=720p AVC + backups selected; low/unknown/incompatible tracks rejected with reasons; old cache is retained but never silently reused.")
    }
}
