import Foundation
import AVFoundation

@main struct VerifyDecode {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for name in ["cfr24", "cfr25", "cfr2997", "vfr", "offset"] {
            let source = root.appendingPathComponent(name + ".mp4")
            let all = try await FrameSampler.timestamps(source, plan: FrameSamplingPlan(mode: .everyFrame))
            let interval = try await FrameSampler.timestamps(source, plan: FrameSamplingPlan(interval_ms: 200))
            FileHandle.standardError.write(Data("Automatic sampling \(name): count=\(all.count), first=\(all.first ?? -1), last=\(all.last ?? -1) ms\n".utf8))
            // Independent, known fixture presentation times; do not let the
            // sampler and decoder silently agree on a shifted or truncated list.
            let expected: [Int64]
            switch name {
            case "cfr24": expected = (0..<24).map { (Int64($0) * 1000 + 23) / 24 }
            case "cfr25": expected = (0..<25).map { Int64($0) * 40 }
            case "cfr2997": expected = (0..<30).map { (Int64($0) * 1001 + 29) / 30 }
            case "vfr": expected = [0, 42, 500, 834, 959]
            default: expected = (0..<25).map { 250 + Int64($0) * 40 }
            }
            guard all == expected else { throw LabelError("Mapped sample timeline mismatch in \(name): \(all), expected \(expected).") }
            guard !all.isEmpty, all == Array(Set(all)).sorted(),
                  interval == (try FrameSamplingPlan(interval_ms: 200).selecting(all)) else {
                throw LabelError("Automatic timestamps did not reflect the source sample timing in \(name).")
            }
            for time in all {
                let decoded: DecodedFrame
                do { decoded = try await FrameDecoder.decode(source, at: time, cid: nil, videoOnly: false) }
                catch { throw LabelError("Automatic sample decode \(name) at \(time) ms failed: \(error.localizedDescription)") }
                guard decoded.evidence.validTiming(request: time, schema: 5),
                      abs(decoded.evidence.pts_ms - Double(time)) <= 1.01 else {
                    throw LabelError("A generated integer timestamp did not decode its actual frame in \(name): request=\(time) ms, actual=\(decoded.evidence.pts_ms) ms.")
                }
            }
            print("Automatic frame sampling \(name): \(all.count) actual sample PTS; every-frame/interval and every generated request decode verified.")
        }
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
        for name in ["progressive720", "progressive-offset720", "progressive-vfr720"] {
            let source = root.appendingPathComponent(name + ".mp4")
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
            defer { try? FileManager.default.removeItem(at: destination) }
            let prepared = try await RemoteVideoValidation.prepare(at: source, videoOnly: destination)
            let outputAudio = try await AVURLAsset(url: prepared.url).loadTracks(withMediaType: .audio)
            guard prepared.url == destination, prepared.dimensions == verified, outputAudio.isEmpty else {
                throw LabelError("Progressive MP4 was not converted to a verified 1280x720 video-only file.")
            }
            let times: [Int64] = name == "progressive-offset720" ? [740, 1100, 1340] : [240, 600, 840]
            for time in times {
                let before = try await FrameDecoder.decode(source, at: time, cid:nil, videoOnly:false)
                let after = try await FrameDecoder.decode(prepared.url, at: time, cid:nil, videoOnly:true)
                guard before.evidence.pixel_sha256 == after.evidence.pixel_sha256,
                      abs(before.evidence.pts_ms - after.evidence.pts_ms) < 0.001 else {
                    throw LabelError("Progressive video extraction changed original pixels or PTS in \(name) at \(time).")
                }
            }
            print("\(name): original 1280x720 pixels and PTS retained; working file has no audio.")
        }
        let silentTarget = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        let untouched = try await RemoteVideoValidation.prepare(at: hd, videoOnly: silentTarget)
        guard untouched.url == hd, !FileManager.default.fileExists(atPath:silentTarget.path) else {
            throw LabelError("An already video-only download was unnecessarily re-exported.")
        }
        let lowTarget = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at:lowTarget) }
        do {
            _ = try await RemoteVideoValidation.prepare(at:root.appendingPathComponent("progressive-low.mp4"),videoOnly:lowTarget)
            throw LabelError("A low-resolution MP4 declared as 720p was accepted.")
        } catch {
            guard error.localizedDescription.contains("低于 720p"), !FileManager.default.fileExists(atPath:lowTarget.path) else { throw error }
        }
        print("720p self-made silent media: file validation and copied download frame retain 1280x720; actual low-resolution files and decoded frames are rejected.")
        print("VFR: manual preview preserves actual PTS. Offset: presentation range is respected.")
    }
}
