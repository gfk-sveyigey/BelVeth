import Foundation

@main
struct Verify {
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw LabelError(message) }
    }

    static func main() async throws {
        try VerifyRedirects.run()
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
            print("\(name): v1 scene-only import/export, v2 sparse unit edit/restore, independent v3 scene/boundary, task delete and cache isolation")
        }
    }
}
