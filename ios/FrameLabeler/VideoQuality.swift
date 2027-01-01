import Foundation

struct VideoDimensions: Codable, Equatable {
    var width: Int
    var height: Int
    var meetsMinimum: Bool { min(width, height) >= 720 }
    var description: String { "\(width) × \(height)" }
}

// One policy is shared by API selection, verified files, cache reuse and decoding.
// Quality IDs/request qn alone never prove the response's pixel dimensions.
enum BilibiliVideoQuality {
    static let policyVersion = 1
    static let nextStep = "请在 B站确认原片清晰度及正常访问权限，或绑定你有权使用的 720p 及以上本地原片。"

    struct PlayInfo: Decodable {
        struct Dash: Decodable {
            struct Track: Decodable {
                var baseUrl: String?
                var base_url: String?
                var mimeType: String?
                var mime_type: String?
                var codecs: String?
                var backupUrl: [String]?
                var backup_url: [String]?
                var bandwidth: Int?
                var width: Int?
                var height: Int?
                var dimensions: VideoDimensions? {
                    guard let width, let height, width > 0, height > 0 else { return nil }
                    return VideoDimensions(width: width, height: height)
                }
                var compatible: Bool {
                    (mimeType ?? mime_type) == "video/mp4" && codecs?.hasPrefix("avc1") == true
                }
            }
            var video: [Track]?
        }
        struct Progressive: Decodable {
            var order: Int?
            var url: String?
            var backup_url: [String]?
        }
        var quality: Int?
        var format: String?
        var video_codecid: Int?
        var dash: Dash?
        var durl: [Progressive]?
    }

    static func candidates(in play: PlayInfo) throws -> [URL] {
        let tracks = play.dash?.video ?? []
        let compatible = tracks.filter(\.compatible)
        let eligible = compatible.filter { $0.dimensions?.meetsMinimum == true }.sorted {
            let left = $0.dimensions!, right = $1.dimensions!
            return (min(left.width, left.height), $0.bandwidth ?? 0) >
                   (min(right.width, right.height), $1.bandwidth ?? 0)
        }
        var seen = Set<URL>()
        let urls = eligible.flatMap { track in
            [track.baseUrl ?? track.base_url ?? ""] + (track.backupUrl ?? track.backup_url ?? [])
        }.compactMap { address -> URL? in
            guard let url = URL(string: address), BilibiliHosts.secure(url),
                  let host = url.host, PublicMediaHost.eligibleName(host), seen.insert(url).inserted else { return nil }
            return url
        }
        guard !urls.isEmpty else {
            let detail: String
            if compatible.contains(where: { $0.dimensions == nil }) {
                detail = "播放响应缺少可用视频轨的完整尺寸，无法确认达到 720p，未下载未知清晰度视频。"
            } else if let largest = compatible.compactMap(\.dimensions).max(by: { min($0.width, $0.height) < min($1.width, $1.height) }), !largest.meetsMinimum {
                detail = "独立视频轨响应最高仅提供 \(largest.description)，低于 720p，未降清晰度下载。"
            } else if !eligible.isEmpty {
                detail = "720p 及以上视频轨未提供合格的 HTTPS 下载地址。"
            } else {
                detail = "当前播放响应未提供可用的 720p 及以上独立 AVC 视频轨；可能受原片、编码或正常访问权限限制。"
            }
            throw LabelError(detail + nextStep)
        }
        return urls
    }

    // A public DASH response can contain only 480p even when the same play API
    // offers a 720p progressive MP4. Its quality label is only a candidate hint:
    // downloaded pixels and the extracted video-only file must still be verified.
    static func progressiveCandidates(in play: PlayInfo) throws -> [URL] {
        guard let quality = play.quality, quality >= 64,
              play.format?.hasPrefix("mp4") == true, play.video_codecid == 7 else {
            throw LabelError("MP4 播放响应未提供标明 720p 及以上的兼容视频；未降清晰度下载。" + nextStep)
        }
        guard let parts = play.durl, parts.count == 1, let part = parts.first,
              part.order == nil || part.order == 1 else {
            throw LabelError("高清 MP4 响应不是可保持原时间轴的单文件，未拼接未知分段。" + nextStep)
        }
        var seen = Set<URL>()
        let urls = ([part.url ?? ""] + (part.backup_url ?? [])).compactMap { address -> URL? in
            guard let url = URL(string: address), BilibiliHosts.secure(url),
                  let host = url.host, PublicMediaHost.eligibleName(host), seen.insert(url).inserted else { return nil }
            return url
        }
        guard !urls.isEmpty else {
            throw LabelError("高清 MP4 未提供合格的 HTTPS 下载地址。" + nextStep)
        }
        return urls
    }

    static func publishedCandidates(
        dash: () async throws -> PlayInfo,
        progressive: () async throws -> PlayInfo
    ) async throws -> [URL] {
        // An API/access failure propagates; it is not a reason to change identities
        // or try another route. Only a successful response lacking eligible tracks
        // makes us ask that same public API for its progressive representation.
        let play = try await dash()
        do { return try candidates(in: play) }
        catch {
            let dashReason = error.localizedDescription
            let mp4 = try await progressive()
            do { return try progressiveCandidates(in: mp4) }
            catch { throw LabelError(dashReason + "\nMP4 候选：" + error.localizedDescription) }
        }
    }

    static func require(_ dimensions: VideoDimensions) throws {
        guard dimensions.meetsMinimum else {
            throw LabelError("实际视频为 \(dimensions.description)，低于 720p，未作为合格网络视频使用。" + nextStep)
        }
    }

    static func reusable(dimensions: VideoDimensions?, policy: Int?) -> Bool {
        policy == policyVersion && dimensions?.meetsMinimum == true
    }
}
