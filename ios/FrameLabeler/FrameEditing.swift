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
