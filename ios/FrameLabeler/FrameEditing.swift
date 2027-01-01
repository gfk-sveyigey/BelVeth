import Foundation

// Local editing state is stored atomically with its workspace, never in exported labels.
struct FrameDraft: Codable, Equatable {
    var source: Clip
    var time_ms: Int64
    var cid: Int64?
    var evidence: Evidence
    var labels: Labels
    var relabel: Bool
    var clearedLabels: Labels?
}

extension Evidence {
    func sameIdentity(as other: Evidence) -> Bool {
        abs(pts_ms - other.pts_ms) < 0.000001 && matchesPixelsAndSize(other)
    }
}

extension Workspace {
    mutating func editFrame(_ request: FrameRequest, evidence: Evidence, cid: Int64?,
                            relabel: Bool = false, clear: Bool = false,
                            edit: (inout Labels) -> Void = { _ in }) throws {
        guard task.frames.contains(request) else { throw LabelError("帧已不属于当前任务。") }
        let saved = task.results?[request.id]
        var draft = drafts?[request.id] ?? FrameDraft(
            source: request.source, time_ms: request.time_ms, cid: cid, evidence: evidence,
            labels: saved?.evidence?.sameIdentity(as: evidence) == true ? (saved?.labels ?? Labels()) : Labels(),
            relabel: relabel)
        guard draft.source == request.source, draft.time_ms == request.time_ms,
              draft.evidence.sameIdentity(as: evidence) else {
            throw LabelError("草稿与当前截图不同。请恢复原片源或先恢复已保存标注。")
        }
        draft.relabel = draft.relabel || relabel
        if clear {
            if draft.labels != Labels() || draft.clearedLabels == nil { draft.clearedLabels = draft.labels }
            draft.labels = Labels()
        }
        edit(&draft.labels)
        if drafts == nil { drafts = [:] }
        drafts?[request.id] = draft
    }

    mutating func commitFrame(_ request: FrameRequest, evidence: Evidence, cid: Int64?) throws {
        if drafts?[request.id] == nil { try editFrame(request, evidence: evidence, cid: cid) }
        guard let draft = drafts?[request.id], draft.source == request.source,
              draft.time_ms == request.time_ms, draft.evidence.sameIdentity(as: evidence) else {
            throw LabelError("草稿与当前截图不同，未覆盖旧标注。")
        }
        let mark = Mark(disposition: "labeled", cid: draft.cid, evidence: draft.evidence, labels: draft.labels)
        if let old = task.results?[request.id] {
            if previousMarks == nil { previousMarks = [:] }
            previousMarks?[request.id] = old
        }
        if task.results == nil { task.results = [:] }
        task.results?[request.id] = mark
        task.schema_version = max(task.schema_version, draft.labels.requiredSchema, evidence.selection == nil ? 1 : 5)
        _ = try task.validated()
        drafts?[request.id] = nil
    }
}

// A sheet works on a local copy. "未标" means no observation, including when
// clearing an older record; it never creates a false zero or an unknown truth.
struct ObservationInput: Equatable, Identifiable {
    static let selectableStates = ["unmarked", "not_applicable", "hidden", "known"]

    let id: UUID
    let original: SparseObservation?
    var draft: SparseObservation
    var state: String
    var reading: String
    var quantity: String

    init(field: ObservationField, original: SparseObservation? = nil) {
        let record = original ?? SparseObservation(field: field.id)
        id = record.id
        self.original = original
        draft = record
        state = original?.state ?? "unmarked"
        reading = record.number.map(String.init) ?? record.name ?? ""
        quantity = record.count.map(String.init) ?? ""
    }

    var field: ObservationField { ObservationField.byID[draft.field]! }
    var isConfirmed: Bool { state == "known" }
    var preservesLegacyState: Bool { !Self.selectableStates.contains(state) }
    var valid: Bool {
        if state == "unmarked" { return true }
        if let original, prepared == original { return original.valid }
        if state == "known", field.allowsQuantity, !quantity.isEmpty, Int(quantity).map({ $0 >= 0 }) != true { return false }
        return prepared?.valid == true
    }
    var prepared: SparseObservation? {
        if state == "unmarked" { return nil }
        if let original, draft == original, state == original.state,
           reading == (original.number.map(String.init) ?? original.name ?? ""),
           quantity == (original.count.map(String.init) ?? "") { return original }
        var result = draft
        result.state = state
        result.position = Self.clean(draft.position)
        result.holder_position = Self.clean(draft.holder_position)
        result.note = Self.clean(draft.note)
        result.name = state == "known" && !field.numeric ? Self.clean(reading) : nil
        result.number = state == "known" && field.numeric ? Self.clean(reading).flatMap(Int.init) : nil
        result.count = state == "known" && !field.numeric ?
            (field.allowsQuantity ? Self.clean(quantity).flatMap(Int.init) : original?.count) : nil
        if result.name != draft.name || result.name == nil { result.stable_id = nil; result.catalog_version = nil }
        return result
    }
    static func clean(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

extension ObservationField {
    var allowsQuantity: Bool {
        ["unit_item", "inventory_item", "consumable", "ground_drop", "pending_loot", "season_choice"].contains(id)
    }
    var inputPrompt: String {
        switch id {
        case "hud_round": "例如 3-2"
        case "hud_streak": "例如 3 连胜"
        case "hud_player", "local_player", "observed_player", "sidebar_player", "actual_opponent": "输入玩家名"
        default: numeric ? "输入\(title)" : "输入名称或可见状态"
        }
    }
}

extension SparseObservation {
    static func stateTitle(_ state: String) -> String {
        switch state {
        case "known": "可确认"
        case "hidden": "不可见"
        case "empty": "明确为空 / 无"
        case "not_applicable": "不适用"
        case "unknown": "未知"
        default: "未标"
        }
    }
}

extension Labels {
    func applying(_ inputs: [ObservationInput]) throws -> Labels {
        var result = self
        var records = observations ?? []
        for input in inputs {
            guard input.valid else { throw LabelError("请补全“\(input.field.title)”的有效读数或位置。") }
            if let old = input.original {
                guard let index = records.firstIndex(where: { $0.id == old.id }), records[index] == old else {
                    throw LabelError("此项标注已变化，请重新打开后编辑。")
                }
                if let replacement = input.prepared { records[index] = replacement }
                else { records.remove(at: index) }
            } else if let replacement = input.prepared { records.append(replacement) }
        }
        result.observations = records.isEmpty ? nil : records
        return result
    }
}

extension Workspace {
    func applyingSheet(_ labels: Labels, baseline: Labels, expectedID: String, evidence: Evidence,
                       cid: Int64?, advance: Bool) throws -> (Workspace, FrameCompletion) {
        guard task.frames.indices.contains(index), task.frames[index].id == expectedID else {
            throw LabelError("当前帧已变化，未把弹窗内容写入其他帧。")
        }
        let request = task.frames[index]
        let current = drafts?[expectedID]?.labels ??
            (task.results?[expectedID]?.evidence?.sameIdentity(as: evidence) == true ? task.results?[expectedID]?.labels : nil) ?? Labels()
        guard current == baseline, Choices.valid(labels), labels.units?.valid != false,
              labels.observations?.allSatisfy(\.valid) != false else {
            throw LabelError("原标注已变化或填写内容无效，请核对后重试。")
        }
        var changed = self
        try changed.editFrame(request, evidence: evidence, cid: cid) { $0 = labels }
        if advance { return try changed.completingFrame(expectedID: expectedID, evidence: evidence, cid: cid, advance: true) }
        return (changed, .saved)
    }
}

// Return a replacement value: the owner persists mark + position in one atomic write.
// A stale completion from the previous frame cannot commit onto the next frame.
enum FrameCompletion: Equatable { case saved, next, finished }
extension Workspace {
    func completingFrame(expectedID: String, evidence: Evidence, cid: Int64?, advance: Bool) throws -> (Workspace, FrameCompletion) {
        guard task.frames.indices.contains(index), task.frames[index].id == expectedID else {
            throw LabelError("当前帧已变化，未重复保存或跳帧。")
        }
        var changed = self
        try changed.commitFrame(task.frames[index], evidence: evidence, cid: cid)
        guard advance else { return (changed, .saved) }
        if index + 1 < task.frames.count {
            changed.index += 1
            return (changed, .next)
        }
        return (changed, .finished)
    }
}
