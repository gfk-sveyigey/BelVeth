import Foundation

enum VerifySheets {
    static func run() throws {
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw LabelError(message) } }
        let gold = ObservationField.byID["hud_gold"]!
        let item = ObservationField.byID["unit_item"]!
        var input = ObservationInput(field: gold)
        try require(input.state == "unmarked" && input.valid && input.prepared == nil, "Opening a sheet created an unknown truth or a zero.")
        try require(try Labels().applying([input]) == Labels(), "An untouched optional field changed labels.")
        input.state = "known"
        try require(!input.valid, "Confirmed gold with no reading was accepted.")
        input.reading = "wrong"
        try require(!input.valid, "A noninteger reading was accepted.")
        input.reading = "0"
        try require(input.valid && input.prepared?.number == 0, "A confirmed zero was treated as missing.")
        input.state = "hidden"
        try require(input.valid && input.prepared?.number == nil && input.prepared?.name == nil && input.reading == "0",
                    "Hidden retained a truth reading, or changing a local choice lost recoverable typing.")
        input.state = "known"
        try require(input.valid && input.prepared?.number == 0, "Re-selecting confirmed lost the local value.")
        let savedGold = input.prepared!
        var remove = ObservationInput(field:gold,original:savedGold)
        remove.state = "unmarked"
        try require(try Labels(observations:[savedGold]).applying([remove]).observations == nil,
                    "Unmarked did not actually remove the targeted old record.")

        let resource = SparseObservation(field:"unit_item",state:"known",position:"board:1,2/item:1",owner:"other",visibility:"partial",
            holder_position:"board:1,2",name:"暴风大剑",stable_id:"DA_Component_BFSword",catalog_version:"19.2",count:1,note:"可见原记录")
        var edit = ObservationInput(field:item,original:resource)
        try require(edit.valid && edit.prepared == resource, "Opening an old record lost its catalog, identity, ownership or notes.")
        edit.reading = "新可见名称"
        try require(edit.valid && edit.prepared?.stable_id == nil && edit.prepared?.catalog_version == nil &&
                    edit.prepared?.owner == "other" && edit.prepared?.position == resource.position,
                    "Editing text kept a stale catalog match or destroyed unrelated metadata.")
        edit.quantity = "-1"
        try require(!edit.valid, "Negative quantity passed.")
        var hidden = ObservationInput(field:item)
        hidden.state = "hidden"
        try require(hidden.valid && hidden.prepared?.position == nil, "An invisible optional item required an invented position.")
        hidden.state = "known"; hidden.reading = "test"
        try require(!hidden.valid, "A known repeated item with no identifying position passed.")
        hidden.draft.position = "bench:1/item:1"
        try require(hidden.valid, "A known repeated item with an explicit position was rejected.")
        for state in ["empty","unknown","not_applicable","hidden"] {
            let old = SparseObservation(field:"unit_item",state:state,position:"shop:2",owner:"other",visibility:"partial",note:"保留")
            let legacy = ObservationInput(field:item,original:old)
            try require(legacy.valid && legacy.prepared == old, "A legacy status was silently converted by a new sheet.")
        }
        let oldCount = SparseObservation(field:"hud_player",state:"known",owner:"self",visibility:"visible",name:"A",count:2,note:"legacy")
        var player = ObservationInput(field:ObservationField.byID["hud_player"]!,original:oldCount)
        player.reading = "B"
        try require(player.valid && player.prepared?.count == 2 && player.prepared?.owner == "self", "Simplifying a field silently deleted legacy metadata.")

        let clip = Clip(bvid:"BV1MZ2zzZEmz",cid:44905204107,part:1)
        let first = FrameRequest(frame_id:"sheet-a",source:clip,time_ms:500)
        let second = FrameRequest(frame_id:"sheet-b",source:clip,time_ms:1000)
        let evidence = Evidence(value:500,timescale:1000,width:1280,height:720,pixel_sha256:String(repeating:"a",count:64))
        let neighborEvidence = Evidence(value:1000,timescale:1000,width:1280,height:720,pixel_sha256:String(repeating:"b",count:64))
        let baseline = Labels(observations:[resource,savedGold])
        let originalMark = Mark(disposition:"labeled",cid:clip.cid,evidence:evidence,labels:baseline)
        let neighborMark = Mark(disposition:"labeled",cid:clip.cid,evidence:neighborEvidence,labels:Labels(match:"neighbor"))
        let workspace = Workspace(task:TaskFile(schema_version:5,task_id:"sheet",frames:[first,second],results:[first.id:originalMark,second.id:neighborMark]))
        var change = ObservationInput(field:gold,original:savedGold)
        change.reading = "42"
        let replacement = try baseline.applying([change])
        try require(replacement.observations?.first == resource && replacement.observations?.last?.id == savedGold.id,
                    "One edited field changed a neighboring observation or its own stable identity.")
        let (drafted, result) = try workspace.applyingSheet(replacement,baseline:baseline,expectedID:first.id,evidence:evidence,cid:clip.cid,advance:false)
        try require(result == .saved && drafted.task == workspace.task && drafted.drafts?[first.id]?.labels == replacement &&
                    workspace.drafts == nil, "A sheet wrote marks or mutated its source before confirmation/persistence.")
        let (finished, outcome) = try workspace.applyingSheet(replacement,baseline:baseline,expectedID:first.id,evidence:evidence,cid:clip.cid,advance:true)
        try require(outcome == .next && finished.index == 1 && finished.task.results?[first.id]?.labels == replacement &&
                    finished.task.results?[second.id] == neighborMark && finished.previousMarks?[first.id] == originalMark,
                    "One keyboard completion failed to save the sheet and advance atomically, or damaged rollback/another frame.")
        try require((try? workspace.applyingSheet(replacement,baseline:Labels(),expectedID:first.id,evidence:evidence,cid:clip.cid,advance:false)) == nil,
                    "A stale baseline overwrote newer labels.")
        try require((try? workspace.applyingSheet(replacement,baseline:baseline,expectedID:second.id,evidence:evidence,cid:clip.cid,advance:true)) == nil,
                    "A late sheet result was written to a different frame.")
        var changedRecord = resource; changedRecord.note = "newer"
        try require((try? Labels(observations:[changedRecord]).applying([ObservationInput(field:item,original:resource)])) == nil,
                    "A stale observation overwrote a newer one.")
        let roundtrip = try JSONDecoder().decode(TaskFile.self,from:finished.task.json()).validated()
        try require(roundtrip == finished.task, "Sheet results lost compatibility on export/import.")
        print("Annotation sheets: unmarked/hidden/confirmed, conditional integer/zero input, legacy metadata, repeated positions, stale-frame guards, cancel isolation and atomic keyboard save/advance verified.")
    }
}
