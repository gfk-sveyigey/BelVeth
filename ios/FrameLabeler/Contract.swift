import Foundation

struct LabelError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Clip: Codable, Hashable {
    var bvid: String?
    var cid: Int64?
    var part: Int
    var local_id: String?

    var key: String { [bvid ?? local_id ?? "", String(part), bvid == nil ? "local" : "bilibili"].joined(separator: "-") }
    var title: String { bvid.map { "\($0) · P\(part)" } ?? (local_id ?? "本地视频") }
}

struct FrameRequest: Codable, Hashable, Identifiable {
    var frame_id: String
    var source: Clip
    var time_ms: Int64
    var id: String { frame_id }
}

struct Evidence: Codable, Equatable {
    var value: Int64
    var timescale: Int32
    var width: Int
    var height: Int
    var pixel_sha256: String
    var pts_ms: Double { Double(value) * 1000 / Double(timescale) }
}

struct Labels: Codable, Equatable {
    var match = ""
    var boundary = "unknown"
    var game_state = "unknown"
    var phase = "unknown"
    var view = "unknown"
    var owners = [String: String]()
    var visibility = [String: String]()
    var overlays = [String]()
    var overlay_status = "unknown"
}

struct Mark: Codable, Equatable {
    var disposition: String
    var cid: Int64?
    var evidence: Evidence?
    var labels: Labels?
}

struct TaskFile: Codable, Equatable {
    var schema_version = 1
    var task_id: String
    var frames: [FrameRequest]
    var results: [String: Mark]?

    func validated() throws -> Self {
        guard schema_version == 1, !task_id.isEmpty, !frames.isEmpty,
              Set(frames.map(\.id)).count == frames.count else {
            throw LabelError("需要版本 1、任务 ID 和至少一个帧 ID 不重复的时间戳。")
        }
        var cids = [String: Int64]()
        for frame in frames {
            let clip = frame.source
            guard !frame.id.isEmpty, (0...604_800_000).contains(frame.time_ms),
                  (1...10000).contains(clip.part),
                  clip.bvid.map({ $0.range(of: "^BV[A-Za-z0-9]{10}$", options: .regularExpression) != nil && $0.count == 12 }) ??
                      (clip.local_id?.isEmpty == false && clip.cid == nil),
                  clip.bvid == nil || clip.local_id == nil,
                  clip.cid.map({ $0 > 0 }) ?? true else {
                throw LabelError("帧 \(frame.id) 的片源、分 P 或毫秒值无效。")
            }
            if let cid = clip.cid {
                if let previous = cids.updateValue(cid, forKey: clip.key), previous != cid {
                    throw LabelError("同一分 P 指定了不同的 CID。")
                }
            }
        }
        let byID = Dictionary(uniqueKeysWithValues: frames.map { ($0.id, $0) })
        for (id, mark) in results ?? [:] {
            guard let frame = byID[id], ["labeled", "skipped"].contains(mark.disposition),
                  frame.source.bvid != nil || mark.cid == nil,
                  mark.cid.map({ $0 > 0 }) ?? true,
                  frame.source.cid == nil || mark.cid == nil || frame.source.cid == mark.cid,
                  (mark.disposition == "labeled") == (mark.labels != nil),
                  mark.labels == nil || mark.evidence != nil else {
                throw LabelError("帧 \(id) 的已保存结果无效。")
            }
            if let evidence = mark.evidence {
                guard evidence.timescale > 0, evidence.width > 0, evidence.height > 0,
                      evidence.pixel_sha256.count == 64,
                      evidence.pixel_sha256.allSatisfy({ "0123456789abcdef".contains($0) }),
                      abs(evidence.pts_ms - Double(frame.time_ms)) <= 25.001 else {
                    throw LabelError("帧 \(id) 的实际时间或尺寸无效。")
                }
            }
            if let labels = mark.labels, !Choices.valid(labels) {
                throw LabelError("帧 \(id) 包含未知标签代码。")
            }
        }
        return self
    }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

enum Choices {
    typealias Entry = (String, String)
    static let unknown: Entry = ("unknown", "未知")
    static let boundary = [unknown, ("within","局内连续"), ("start","开局边界"), ("end","结束边界"), ("between","两局之间"), ("transition","边界过渡")]
    static let game = [unknown, ("outside","局外"), ("queue","排队"), ("loading","加载"), ("in_game","局内"), ("results","结算"), ("exited","退出"), ("paused","暂停"), ("reconnecting","重连"), ("signal_lost","断流")]
    static let phase = [unknown, ("outside","局外"), ("loading","加载"), ("opening","开场"), ("pve_prep","野怪备战"), ("pve_combat","野怪交战"), ("prep","玩家备战"), ("combat","玩家交战"), ("carousel","选秀"), ("settling","等待结算"), ("results","结算"), ("transition","转场"), ("not_applicable","不适用")]
    static let view = [unknown, ("own","己方"), ("scout","局内侦察"), ("post_elimination","淘汰后观战"), ("external_ob","外部观战"), ("not_applicable","不适用")]
    static let regions: [Entry] = [("top","顶栏"), ("economy","经济栏 / HUD"), ("shop","商店"), ("board","棋盘"), ("bench","备战席"), ("sidebar","右栏")]
    static let owner = [unknown, ("self","己方"), ("other","他方"), ("public","公共"), ("shared","多玩家共享"), ("not_applicable","不适用")]
    static let visibility = [unknown, ("visible","可见"), ("partial","部分可见"), ("hidden","不可见 / 遮挡"), ("not_applicable","不适用")]
    static let overlayState: [Entry] = [unknown, ("known","可判断"), ("partial","部分可判断")]
    static let overlays: [Entry] = [
        ("augment","强化选择"), ("equipment","装备选择"), ("season","赛季机制"), ("loot","战利品选择"),
        ("planner","小队规划器"), ("detail","详情 / 悬浮"), ("combat_stats","战斗统计"),
        ("drag","拖动"), ("portal","传送"), ("carousel_entry","选秀入场"), ("execution","处决过场"),
        ("placement","名次面板"), ("levelup","升级提示"), ("starup","升星提示"),
        ("embedded","嵌套画面"), ("other","其他")
    ]

    static func valid(_ labels: Labels) -> Bool {
        func contains(_ choices: [Entry], _ value: String) -> Bool { choices.contains { $0.0 == value } }
        return contains(boundary, labels.boundary) && contains(game, labels.game_state) &&
            contains(phase, labels.phase) && contains(view, labels.view) &&
            contains(overlayState, labels.overlay_status) &&
            (labels.overlay_status != "unknown" || labels.overlays.isEmpty) &&
            Set(labels.overlays).count == labels.overlays.count &&
            labels.overlays.allSatisfy { contains(overlays, $0) } &&
            labels.owners.allSatisfy { contains(regions, $0.key) && contains(owner, $0.value) } &&
            labels.visibility.allSatisfy { contains(regions, $0.key) && contains(visibility, $0.value) }
    }
}
