import Foundation
import AVFoundation

@main struct VerifyDecode {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for name in ["cfr24", "cfr25", "cfr2997"] {
            let url = root.appendingPathComponent(name + ".mp4")
            let frame = try await FrameDecoder.decode(url, at: 36, cid: nil, videoOnly: false)
            guard frame.image.width == 64, frame.image.height == 64, frame.evidence.selection == "nearest",
                  frame.evidence.validTiming(request: 36, schema: 5) else {
                throw LabelError("Unexpected automatic evidence in \(name).")
            }
            let same = try await FrameDecoder.decode(url, at: 36, cid: nil, videoOnly: false, restore: frame.evidence)
            guard same.evidence == frame.evidence else { throw LabelError("Could not restore exact PTS in \(name).") }
            print("\(name): requested 36 ms, decoded \(frame.evidence.pts_ms) ms")
        }
        let vfr = root.appendingPathComponent("vfr.mp4")
        let manual = try await FrameDecoder.decode(vfr, at: 260, cid: nil, videoOnly: false, previewAt: 500)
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
            _ = try await FrameDecoder.decode(offset, at: outside, cid: nil, videoOnly: false)
            throw LabelError("Out-of-range request unexpectedly decoded.")
        } catch {
            guard error.localizedDescription.contains("时间超出视频轨范围") else { throw error }
        }
        _ = try await FrameDecoder.decode(offset, at: 530, cid: nil, videoOnly: false)
        let hd = root.appendingPathComponent("quality720.mp4")
        let verified = try await RemoteVideoValidation.dimensions(at: hd)
        let downloadedCopy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try FileManager.default.copyItem(at: hd, to: downloadedCopy)
        defer { try? FileManager.default.removeItem(at: downloadedCopy) }
        let decodedHD = try await FrameDecoder.decode(downloadedCopy, at: 500, cid: nil, videoOnly: true)
        guard verified == VideoDimensions(width:1280,height:720), decodedHD.image.width == 1280, decodedHD.image.height == 720,
              decodedHD.evidence.width == 1280, decodedHD.evidence.height == 720 else {
            throw LabelError("720p downloaded bytes were reduced during frame extraction.")
        }
        for stage in ["file", "frame"] {
            do {
                if stage == "file" { _ = try await RemoteVideoValidation.dimensions(at: vfr) }
                else { _ = try await FrameDecoder.decode(vfr, at: 500, cid: nil, videoOnly: true) }
                throw LabelError("A low-resolution remote " + stage + " passed.")
            } catch {
                guard error.localizedDescription.contains("低于 720p") else { throw error }
            }
        }
        print("720p self-made silent media: file validation and copied download frame retain 1280x720; actual low-resolution files and decoded frames are rejected.")
        print("VFR: manual preview preserves actual PTS. Offset: presentation range is respected.")
    }
}
