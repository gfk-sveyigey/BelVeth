import Foundation

@main
struct Verify {
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw LabelError(message) }
    }

    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let decoder = JSONDecoder()
        for name in ["local-task.json", "authorized-bilibili-task.json"] {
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

            var invalid = edited
            invalid.frames.append(first)
            try require((try? invalid.validated()) == nil, "Duplicate ID was accepted.")
            invalid = edited
            invalid.results?[first.id]?.evidence?.value += 26
            try require((try? invalid.validated()) == nil, "Outlier PTS was accepted.")
            invalid = edited
            invalid.results?[first.id]?.labels?.view = "invalid"
            try require((try? invalid.validated()) == nil, "Invalid label was accepted.")
            print("\(name): imported, labeled, skipped, exported, reimported")
        }
    }
}
