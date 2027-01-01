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
    var selection: String?
    var delta_ms: Double?
    var tolerance_ms: Double?
    var pts_ms: Double { Double(value) * 1000 / Double(timescale) }

    func matchesPixelsAndSize(_ other: Evidence) -> Bool {
        width == other.width && height == other.height && pixel_sha256 == other.pixel_sha256
    }
    func validTiming(request: Int64, schema: Int) -> Bool {
        let deviation = pts_ms - Double(request)
        guard let selection else { return delta_ms == nil && tolerance_ms == nil && abs(deviation) <= 25.001 }
        guard schema >= 5, let delta_ms, abs(delta_ms - deviation) <= 0.001 else { return false }
        switch selection {
        case "nearest": return tolerance_ms.map { $0 >= 25 && $0 <= 50 && abs(deviation) <= $0 + 0.001 } == true
        case "manual": return tolerance_ms == nil
        default: return false
        }
    }

    static func automaticTolerance(fps: Double) -> Double {
        guard fps.isFinite, fps > 0 else { return 25 }
        return min(50, max(25, 1000 / fps))
    }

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
    var units: UnitLabels?
    var observations: [SparseObservation]?

    var requiredSchema: Int {
        if observations?.isEmpty == false || units?.hasDisplayNames == true { return 4 }
        if ["lobby", "transition", "other"].contains(game_state) ||
            ["outside", "not_applicable"].contains(boundary) { return 3 }
        return units == nil ? 1 : 2
    }
}

enum UnitRegion: String, CaseIterable, Identifiable {
    case board, bench, shop
    var id: String { rawValue }
    var title: String {
        switch self {
        case .board: "棋盘"
        case .bench: "备战席"
        case .shop: "商店"
        }
    }
    var count: Int {
        switch self {
        case .board: 28
        case .bench: 9
        case .shop: 5
        }
    }
    func title(at position: Int) -> String {
        self == .board ? "第 \(position / 7 + 1) 行 · 第 \(position % 7 + 1) 列" : "第 \(position + 1) 槽"
    }
    func key(at position: Int) -> String {
        self == .board ? "\(position / 7 + 1),\(position % 7 + 1)" : String(position + 1)
    }
}

struct UnitMark: Codable, Equatable {
    var state: String
    var champion_id: String?
    var patch: String?
    var display_name: String?

    var valid: Bool {
        if state == "known" { return champion_id?.isEmpty == false && patch?.isEmpty == false && display_name?.isEmpty != true }
        if state == "visible_name" { return display_name?.isEmpty == false && champion_id == nil && patch == nil }
        return ["empty", "occupied_unknown", "hidden"].contains(state) && champion_id == nil && patch == nil && display_name == nil
    }
}

struct UnitLabels: Codable, Equatable {
    var board: [String: UnitMark]?
    var bench: [String: UnitMark]?
    var shop: [String: UnitMark]?

    subscript(region: UnitRegion) -> [String: UnitMark] {
        get {
            switch region {
            case .board: board ?? [:]
            case .bench: bench ?? [:]
            case .shop: shop ?? [:]
            }
        }
        set {
            let marks = newValue.isEmpty ? nil : newValue
            switch region {
            case .board: board = marks
            case .bench: bench = marks
            case .shop: shop = marks
            }
        }
    }

    var hasDisplayNames: Bool { UnitRegion.allCases.contains { self[$0].values.contains { $0.display_name != nil } } }
    var isEmpty: Bool { UnitRegion.allCases.allSatisfy { self[$0].isEmpty } }
    var valid: Bool {
        UnitRegion.allCases.allSatisfy { region in
            let keys = Set((0..<region.count).map { region.key(at: $0) })
            return self[region].allSatisfy { keys.contains($0.key) && $0.value.valid }
        }
    }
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

    func validated(allowEmptyFrames: Bool = false) throws -> Self {
        guard (1...5).contains(schema_version), !task_id.isEmpty, (allowEmptyFrames || !frames.isEmpty),
              Set(frames.map(\.id)).count == frames.count else {
            throw LabelError("需要版本 1 至 5、任务 ID 和至少一个帧 ID 不重复的时间戳。")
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
                      evidence.validTiming(request: frame.time_ms, schema: schema_version) else {
                    throw LabelError("帧 \(id) 的实际时间或尺寸无效。")
                }
            }
            if let labels = mark.labels, !Choices.valid(labels) ||
                schema_version < labels.requiredSchema || (labels.units.map { !$0.valid } ?? false) ||
                (labels.observations.map { records in
                    Set(records.map(\.id)).count != records.count || records.contains { !$0.valid }
                } ?? false) {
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
    static let boundary = [unknown, ("start","开局"), ("within","局中"), ("end","结束"), ("outside","局外"), ("not_applicable","不适用"), ("between","两局之间"), ("transition","边界过渡")]
    static let game = [unknown, ("in_game","对局内"), ("lobby","客户端大厅"), ("queue","匹配 / 排队"), ("loading","载入"), ("results","赛后结算"), ("transition","转场 / 切片"), ("other","其他画面"), ("outside","局外（未细分）"), ("exited","退出"), ("paused","暂停"), ("reconnecting","重连"), ("signal_lost","断流")]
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

struct LocalVideo: Codable {
    var filename: String
    var displayName: String
}

struct Workspace: Codable {
    var task: TaskFile
    var index = 0
    var lastExportedResults: [String: Mark]?
    var drafts: [String: FrameDraft]?
    var previousMarks: [String: Mark]?
    var retainedSources: [Clip]?
    var pendingSampling: FrameSamplingRequest?
    var removedFrames: [RemovedFrame]?
    var lastExportedFrames: [FrameRequest]?
    var hasUnexported: Bool {
        let current = task.results ?? [:]
        return drafts?.isEmpty == false || (!current.isEmpty && current != (lastExportedResults ?? [:])) ||
            (lastExportedFrames.map { $0 != task.frames } ?? (removedFrames?.isEmpty == false))
    }
    var videos = [String: LocalVideo]()
    var sources: [Clip] {
        var seen = Set<String>()
        let candidates = task.frames.map(\.source) + (retainedSources ?? []) +
            (pendingSampling.map { [$0.clip] } ?? []) + (removedFrames ?? []).map { $0.request.source }
        return candidates.filter { seen.insert($0.key).inserted }
    }
    func validated() throws -> Self {
        _ = try task.validated(allowEmptyFrames: !sources.isEmpty)
        guard (task.frames.isEmpty && index == 0) || task.frames.indices.contains(index) else {
            throw LabelError("工作记录中的帧位置无效。")
        }
        let sourceChecks = sources.enumerated().map { FrameRequest(frame_id: String($0.offset), source: $0.element, time_ms: 0) }
        _ = try TaskFile(task_id: task.task_id, frames: sourceChecks).validated()
        if let pendingSampling {
            guard pendingSampling.plan.valid, task.frames.isEmpty, task.results?.isEmpty != false, drafts?.isEmpty != false else {
                throw LabelError("待生成帧的任务内容无效。")
            }
        }
        var removedIDs = Set(task.frames.map(\.id))
        for removed in removedFrames ?? [] {
            guard removed.index >= 0, removedIDs.insert(removed.request.id).inserted,
                  removed.draft.map({ $0.source == removed.request.source && $0.time_ms == removed.request.time_ms }) ?? true else {
                throw LabelError("已删除帧的恢复记录无效。")
            }
            let result = removed.mark.map { [removed.request.id: $0] }
            _ = try TaskFile(schema_version: task.schema_version, task_id: task.task_id, frames: [removed.request], results: result).validated()
        }
        return self
    }
}

struct WorkspaceLibrary: Codable {
    var selected: String?
    var workspaces = [String: Workspace]()

    mutating func setVideo(_ replacement: LocalVideo?, taskID: String, clipKey: String) throws -> String? {
        guard var workspace = workspaces[taskID],
              workspace.sources.contains(where: { $0.key == clipKey }) else {
            throw LabelError("当前任务已没有这个分 P。")
        }
        let previous = workspace.videos[clipKey]
        workspace.videos[clipKey] = replacement
        workspaces[taskID] = workspace
        guard let previous, !workspaces.values.contains(where: { item in
            item.videos.values.contains { $0.filename == previous.filename }
        }) else { return nil }
        return previous.filename
    }

    mutating func remove(_ id: String) -> Set<String> {
        guard let removed = workspaces.removeValue(forKey: id) else { return [] }
        if selected == id { selected = workspaces.keys.sorted().first }
        let retained = Set(workspaces.values.flatMap { $0.videos.values.map(\.filename) })
        return Set(removed.videos.values.map(\.filename)).subtracting(retained)
    }
}

struct ObservationField: Identifiable {
    enum Catalog: String { case items, traits, champions }
    let id: String
    let title: String
    let locationPrompt: String?
    let numeric: Bool
    let catalog: Catalog?

    init(_ id: String, _ title: String, at location: String? = nil, numeric: Bool = false, catalog: Catalog? = nil) {
        self.id = id
        self.title = title
        locationPrompt = location
        self.numeric = numeric
        self.catalog = catalog
    }

    static let groups: [(String, [Self])] = [
        ("状态信息与按钮", [
            .init("hud_gold", "金币", numeric: true), .init("hud_hp", "血量", numeric: true),
            .init("hud_level", "等级", numeric: true), .init("hud_xp_current", "当前经验", numeric: true),
            .init("hud_xp_threshold", "升级所需经验", numeric: true),
            .init("hud_round", "回合"), .init("hud_countdown", "倒计时（秒）", numeric: true),
            .init("hud_population", "已上场人口", numeric: true), .init("hud_population_cap", "人口上限", numeric: true),
            .init("hud_streak", "连胜 / 连败"), .init("hud_free_refresh", "免费刷新次数", numeric: true),
            .init("hud_player", "状态栏玩家"), .init("local_player", "操作玩家"),
            .init("observed_player", "当前查看的玩家"), .init("game_mode", "游戏模式"),
            .init("view_control", "观战 / 回放 / 返回按钮", at: "按钮位置，如右下角"),
            .init("hud_control", "按钮状态或价格", at: "按钮名，如经验、刷新、锁店")
        ]),
        ("装备、物品与战利品", [
            .init("unit_item", "棋子携带装备 / 散件", at: "棋盘行列或备战席槽 ＋ 装备槽", catalog: .items),
            .init("inventory_item", "装备栏装备 / 散件", at: "装备栏位置或槽号", catalog: .items),
            .init("consumable", "消耗品", at: "可见位置或槽号", catalog: .items),
            .init("ground_drop", "地面掉落", at: "画面位置，如棋盘左下", catalog: .items),
            .init("pending_loot", "待领战利品", at: "界面位置或奖励槽", catalog: .items)
        ]),
        ("羁绊与选择", [
            .init("trait", "羁绊", at: "羁绊栏行号", catalog: .traits),
            .init("trait_count", "羁绊当前人数", at: "羁绊栏行号", numeric: true),
            .init("trait_tier", "羁绊当前档 / 激活状态", at: "羁绊栏行号"),
            .init("trait_next", "羁绊下一档条件", at: "羁绊栏行号"),
            .init("trait_detail", "羁绊详情", at: "羁绊栏行号"),
            .init("augment_choice", "强化选项", at: "面板及候选槽"),
            .init("equipment_choice", "装备选项", at: "面板及候选槽", catalog: .items),
            .init("season_choice", "赛季资源 / 战利品选项", at: "面板及候选槽", catalog: .items),
            .init("carousel_unit", "选秀棋子", at: "环形位置，如 3 点位", catalog: .champions),
            .init("carousel_item", "选秀棋子携带装备", at: "环形位置，如 3 点位", catalog: .items),
            .init("choice_control", "选择 / 刷新控件状态", at: "面板和对应控件"),
            .init("choice_timer", "选择面板倒计时（秒）", at: "面板", numeric: true),
            .init("choice_remaining", "选择 / 刷新剩余次数", at: "面板和对应控件", numeric: true),
            .init("choice_detail", "稀有度、效果或提示文字", at: "面板及候选槽"),
            .init("carousel_state", "选秀释放 / 移动 / 已选线索", at: "环形位置或玩家"),
            .init("carousel_coverage", "选秀候选可见范围")
        ]),
        ("右侧玩家与对手", [
            .init("sidebar_player", "玩家名", at: "玩家行号"),
            .init("sidebar_hp", "玩家血量", at: "玩家行号", numeric: true),
            .init("sidebar_rank", "可见名次", at: "玩家行号", numeric: true),
            .init("sidebar_event", "玩家事件（升级 / 升星等）", at: "玩家行号和同一行内的事件位置"),
            .init("sidebar_event_unit", "事件棋子", at: "玩家行号和事件位置", catalog: .champions),
            .init("sidebar_event_level", "事件目标等级", at: "玩家行号和事件位置", numeric: true),
            .init("sidebar_event_star", "事件目标星级", at: "玩家行号和事件位置", numeric: true),
            .init("sidebar_player_state", "存活 / 高亮 / 连胜徽标", at: "玩家行号"),
            .init("sidebar_coverage", "玩家列表可见范围"),
            .init("potential_opponent", "下一轮潜在对手标记", at: "玩家行号"),
            .init("potential_opponent_coverage", "候选集合可见范围"),
            .init("actual_opponent", "当前实际交战对手")
        ]),
        ("战斗、规划器与其它", [
            .init("combat_stats_state", "战斗统计面板状态"),
            .init("combat_stats_unit", "统计行的棋子", at: "阵营 ＋ 行号", catalog: .champions),
            .init("combat_stats_value", "统计数值", at: "阵营 ＋ 行号 ＋ 指标列", numeric: true),
            .init("planner_state", "规划器展开 / 收起"),
            .init("planner_slot", "规划器阵容槽", at: "阵容槽号", catalog: .champions),
            .init("planner_shop_mark", "商店规划器标记", at: "商店槽号（1–5）"),
            .init("unit_star", "棋子星级", at: "棋盘行列或备战席槽", numeric: true),
            .init("unit_detail", "棋子详情 / 选中 / 临时状态", at: "目标位置"),
            .init("unit_combat_side", "棋子可见阵营与存活状态", at: "目标位置"),
            .init("unit_health_mana", "棋子血量 / 法力线索", at: "目标位置 ＋ 指标"),
            .init("unit_drag", "拖动起点 / 悬浮 / 高亮", at: "目标位置"),
            .init("shop_control", "商店面板与按钮状态"),
            .init("shop_card_state", "卡面禁用、赛季标或直接可见价签", at: "商店槽号（1–5）"),
            .init("region_coverage", "区域完整性", at: "棋盘、备战席、商店等区域"),
            .init("overlay_instance", "叠加层实例、归属及覆盖位置", at: "界面位置或弹层编号"),
            .init("season_variant", "赛季变体、解锁与计数", at: "可见面板 / 资源位置"),
            .init("terminal_player_state", "终局称号、结果或继续观看按钮", at: "玩家行或控件"),
            .init("inventory_control", "物品使用、结算或领取控件", at: "栏位 / 面板位置"),
            .init("placement", "结算名次", numeric: true),
            .init("other_visible", "其它可见信息", at: "位置或项目")
        ])
    ]

    static let byID = Dictionary(uniqueKeysWithValues: groups.flatMap { $0.1 }.map { ($0.id, $0) })
}

struct SparseObservation: Codable, Equatable, Identifiable {
    var id = UUID()
    var field: String
    var state = "unknown"
    var position: String?
    var owner: String?
    var visibility: String?
    var holder_position: String?
    var name: String?
    var stable_id: String?
    var catalog_version: String?
    var number: Int?
    var count: Int?
    var note: String?

    var valid: Bool {
        guard let type = ObservationField.byID[field],
              ["known", "empty", "hidden", "unknown", "not_applicable"].contains(state),
              owner.map({ value in Choices.owner.contains { $0.0 == value } }) ?? true,
              visibility.map({ value in Choices.visibility.contains { $0.0 == value } }) ?? true,
              (count ?? 0) >= 0,
              (stable_id == nil) == (catalog_version == nil) else { return false }
        // "不可见" or "不适用" can describe this whole optional field without
        // fabricating the location of an unseen or inapplicable item. A confirmed value
        // (or an explicitly empty slot) still needs its identifying position.
        if ["known", "empty"].contains(state), type.locationPrompt != nil && position?.isEmpty != false { return false }
        if state != "known" { return name == nil && stable_id == nil && number == nil && count == nil }
        if type.numeric {
            guard let number, name == nil, stable_id == nil, count == nil else { return false }
            if field == "unit_star" || field == "sidebar_event_star" { return (1...4).contains(number) }
            return true
        }
        return number == nil && name?.isEmpty == false &&
            (stable_id == nil || (stable_id?.isEmpty == false && catalog_version?.isEmpty == false && type.catalog != nil))
    }
}
