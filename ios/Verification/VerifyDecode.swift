import Foundation
import AVFoundation

@main struct VerifyDecode {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for name in ["cfr24", "cfr25", "cfr2997"] {
            let url = root.appendingPathComponent(name + ".mp4")
            let frame = try await FrameDecoder.decode(url, at: 36, cid: nil, videoOnly: true)
            guard frame.image.width == 64, frame.image.height == 64, frame.evidence.selection == "nearest",
                  frame.evidence.validTiming(request: 36, schema: 5) else {
                throw LabelError("Unexpected automatic evidence in \(name).")
            }
            let same = try await FrameDecoder.decode(url, at: 36, cid: nil, videoOnly: true, restore: frame.evidence)
            guard same.evidence == frame.evidence else { throw LabelError("Could not restore exact PTS in \(name).") }
            print("\(name): requested 36 ms, decoded \(frame.evidence.pts_ms) ms")
        }
        let vfr = root.appendingPathComponent("vfr.mp4")
        let manual = try await FrameDecoder.decode(vfr, at: 260, cid: nil, videoOnly: true, previewAt: 500)
        guard manual.evidence.selection == "manual", manual.evidence.validTiming(request: 260, schema: 5),
              abs(manual.evidence.pts_ms - 500) < 0.01 else {
            throw LabelError("VFR manual preview did not preserve selection provenance.")
        }
        let offset = root.appendingPathComponent("offset.mp4")
        let offsetAsset = AVURLAsset(url: offset)
        let track = try await offsetAsset.loadTracks(withMediaType: .video)[0]
        let range = try await track.load(.timeRange)
        let outside = Int64(((range.end.seconds + 0.5) * 1000).rounded())
        do {
            _ = try await FrameDecoder.decode(offset, at: outside, cid: nil, videoOnly: true)
            throw LabelError("Out-of-range request unexpectedly decoded.")
        } catch {
            guard error.localizedDescription.contains("时间超出视频轨范围") else { throw error }
        }
        _ = try await FrameDecoder.decode(offset, at: 530, cid: nil, videoOnly: true)
        print("VFR: manual preview preserves actual PTS. Offset: presentation range is respected.")
    }
}
