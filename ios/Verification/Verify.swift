import Foundation

@main
struct Verify {
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw LabelError(message) }
    }

    static func main() async throws {
        try VerifyWorkflow.run()
        try VerifyFrameSelection.run()
        try VerifySheets.run()
        try await VerifyVideoQuality.run()
        try await VerifyRedirects.run()
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let decoder = JSONDecoder()
        try await VerifyImports.run(task: directory.appendingPathComponent("authorized-qitu-task.json"))
        for name in ["authorized-bilibili-task.json", "authorized-qitu-task.json"] {
            let original = try decoder.decode(TaskFile.self, from: Data(contentsOf: directory.appendingPathComponent(name))).validated()
            var edited = original
            let first = original.frames[0]
            let second = original.frames[1]
            let labels = Labels(match: "verify-match", boundary: "start", game_state: "in_game",
                                phase: "prep", view: "scout", owners: ["board": "other", "shop": "unknown"],
                                visibility: ["shop": "hidden"], overlays: ["detail", "levelup"], overlay_status: "partial")
            // Synthetic record for schema verification. Apple-side integration uses the actual pixel digest.
            let evidence = Evidence(value: first.time_ms, timescale: 1000, width: 640, height: 360,
                                    pixel_sha256: String(repeating: "a", count: 64))
            edited.results = [
                first.id: Mark(disposition: "labeled", cid: first.source.cid, evidence: evidence, labels: labels),
                second.id: Mark(disposition: "skipped", cid: second.source.cid, evidence: nil, labels: nil)
            ]
            var v5 = edited
            v5.schema_version = 5
            v5.results?[first.id]?.evidence?.value += 40
            v5.results?[first.id]?.evidence?.selection = "nearest"
            v5.results?[first.id]?.evidence?.delta_ms = 40
            v5.results?[first.id]?.evidence?.tolerance_ms = Evidence.automaticTolerance(fps: 24)
            let recovered = try decoder.decode(TaskFile.self, from: v5.json()).validated()
            try require(recovered == v5, "An automatically selected frame outside the old 25 ms bound was lost.")
            v5.results?[first.id]?.evidence?.value += 1000
            v5.results?[first.id]?.evidence?.delta_ms = 1040
            try require((try? v5.validated()) == nil, "Far automatic PTS was accepted.")
            v5.results?[first.id]?.evidence?.selection = "manual"
            v5.results?[first.id]?.evidence?.tolerance_ms = nil
            let manual = try decoder.decode(TaskFile.self, from: v5.json()).validated()
            try require(manual == v5, "Manual PTS provenance was lost in v5.")
            let imported = try decoder.decode(TaskFile.self, from: edited.json()).validated()
            try require(imported == edited, "Task or result changed after JSON round trip.")
            try require(imported.frames == original.frames, "Source, part, requested time or frame ID changed.")
            try require(imported.results?.count == 2, "Missing distinction between skipped and pending.")

            try require(imported.results?[first.id]?.labels?.units == nil, "Scene-only v1 grew unit labels.")
            var sparse = UnitLabels()
            sparse[.board]["1,7"] = UnitMark(state: "known", champion_id: "DA_19_Ahri", patch: "19.2")
            sparse[.bench]["3"] = UnitMark(state: "occupied_unknown")
            sparse[.shop]["5"] = UnitMark(state: "hidden")
            var v2 = edited
            v2.schema_version = 2
            v2.results?[first.id]?.labels?.units = sparse
            let restored = try decoder.decode(TaskFile.self, from: v2.json()).validated()
            try require(restored == v2, "Sparse annotations changed after round trip.")
            try require(restored.results?[first.id]?.labels?.units?[.board]["1,6"] == nil,
                        "Unmarked positions became truth.")
            v2.results?[first.id]?.labels?.units?[.shop]["5"] = UnitMark(state: "empty")
            v2.results?[first.id]?.labels?.units?[.bench]["3"] = nil
            let corrected = try decoder.decode(TaskFile.self, from: v2.json()).validated()
            try require(corrected == v2 && corrected.results?[first.id]?.labels?.units?.bench == nil,
                        "Editing did not preserve empty versus unannotated.")
            var wrongPosition = v2
            wrongPosition.results?[first.id]?.labels?.units?[.shop]["6"] = UnitMark(state: "empty")
            try require((try? wrongPosition.validated()) == nil, "An out-of-range shop slot was accepted.")

            for (scene, boundary) in [("lobby", "outside"), ("queue", "outside"), ("loading", "unknown"),
                                      ("results", "unknown"), ("transition", "not_applicable"),
                                      ("other", "not_applicable"), ("unknown", "unknown"),
                                      ("in_game", "within")] {
                var v3 = v2
                v3.schema_version = 3
                v3.results?[first.id]?.labels?.game_state = scene
                v3.results?[first.id]?.labels?.boundary = boundary
                v3.results?[first.id]?.labels?.phase = "not_applicable"
                v3.results?[first.id]?.labels?.view = "not_applicable"
                let sceneOnly = scene != "unknown"
                if sceneOnly { v3.results?[first.id]?.labels?.units = nil }
                if scene == "in_game" {
                    v3.results?[first.id]?.labels?.phase = "carousel"
                    v3.results?[first.id]?.labels?.view = "post_elimination"
                }
                let roundTrip = try decoder.decode(TaskFile.self, from: v3.json()).validated()
                try require(roundTrip == v3, "Independent scene, boundary or partial annotations did not round trip.")
            }

            var v4 = v2
            v4.schema_version = 4
            v4.results?[first.id]?.labels?.units?[.board]["1,7"]?.display_name = "阿狸"
            let observations: [SparseObservation] = [
                .init(field: "hud_gold", state: "known", owner: "self", visibility: "visible", number: 0),
                .init(field: "unit_star", state: "known", position: "board:1,7", number: 3),
                .init(field: "unit_item", state: "known", position: "board:1,7/item:1", owner: "self",
                      holder_position: "board:1,7", name: "暴风大剑", stable_id: "DA_Component_BFSword", catalog_version: "19.2"),
                .init(field: "unit_item", state: "known", position: "board:1,7/item:2", owner: "self",
                      holder_position: "board:1,7", name: "适应性头盔", stable_id: "DA_AdaptiveHelm", catalog_version: "19.2"),
                .init(field: "inventory_item", state: "empty", position: "slot:2"),
                .init(field: "ground_drop", state: "hidden", position: "lower-left", visibility: "hidden"),
                .init(field: "augment_choice", state: "known", position: "slot:1", name: "仅画面可见名称"),
                .init(field: "potential_opponent", state: "unknown", position: "row:3"),
                .init(field: "combat_stats_value", state: "known", position: "self/row:2/damage", number: 1200)
            ]
            v4.results?[first.id]?.labels?.observations = observations
            let extended = try decoder.decode(TaskFile.self, from: v4.json()).validated()
            try require(extended == v4 && extended.results?[first.id]?.labels?.units?[.board]["1,7"]?.display_name == "阿狸",
                        "Sparse cross-area observations or older unit labels changed.")
            try require(extended.results?[first.id]?.labels?.observations?.contains { $0.field == "hud_hp" } == false,
                        "Unannotated fields became observations.")
            v4.results?[first.id]?.labels?.observations?[0].number = 2
            v4.results?[first.id]?.labels?.observations?.remove(at: 4)
            let editedObservations = try decoder.decode(TaskFile.self, from: v4.json()).validated()
            try require(editedObservations == v4 && editedObservations.results?[first.id]?.labels?.observations?[0].id == observations[0].id,
                        "Observation edit changed its identity or did not remove a cleared observation.")
            var unsupportedStar = v4
            unsupportedStar.results?[first.id]?.labels?.observations?[1].number = 5
            try require((try? unsupportedStar.validated()) == nil, "A star count outside the supported range was accepted.")
            v4.results?[first.id]?.labels?.observations?[0].state = "hidden"
            try require((try? v4.validated()) == nil, "Hidden reading retained a ground-truth number.")

            var library = WorkspaceLibrary(selected: "remove", workspaces: [
                "remove": Workspace(task: edited, videos: ["x": .init(filename: "delete.mp4", displayName: "delete"),
                                                           "y": .init(filename: "shared.mp4", displayName: "shared")]),
                "keep": Workspace(task: original, videos: ["y": .init(filename: "shared.mp4", displayName: "shared")])
            ])
            try require(library.workspaces["remove"]!.hasUnexported, "New results not marked unexported.")
            library.workspaces["remove"]!.lastExportedResults = edited.results
            try require(!library.workspaces["remove"]!.hasUnexported, "Exported snapshot remains unexported.")
            let unused = library.remove("remove")
            let reloaded = try decoder.decode(WorkspaceLibrary.self, from: JSONEncoder().encode(library))
            try require(unused == ["delete.mp4"] && reloaded.selected == "keep" && reloaded.workspaces.count == 1,
                        "Delete changed another task or retained the deleted selection.")
            _ = library.remove("keep")
            try require(library.selected == nil && library.workspaces.isEmpty, "Deleting the last task did not clear selection.")

            var invalid = edited
            invalid.frames.append(first)
            try require((try? invalid.validated()) == nil, "Duplicate ID was accepted.")
            invalid = edited
            invalid.results?[first.id]?.evidence?.value += 26
            try require((try? invalid.validated()) == nil, "Outlier PTS was accepted.")
            invalid = edited
            invalid.results?[first.id]?.labels?.view = "invalid"
            try require((try? invalid.validated()) == nil, "Invalid label was accepted.")
            print("\(name): v1 scene-only import/export, v2 sparse unit edit/restore, independent v3 scene/boundary, v4 sparse cross-region observations, task delete and cache isolation")
        }
    }
}
