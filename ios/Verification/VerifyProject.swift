import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let project = root.appendingPathComponent("FrameLabeler.xcodeproj")
let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: project.appendingPathComponent("project.pbxproj")), format: nil) as! [String: Any]
let objects = plist["objects"] as! [String: [String: Any]]
let projectObject = objects[plist["rootObject"] as! String]!
var resolved = [String: URL]()
func resolve(_ id: String, at directory: URL) {
    let object = objects[id]!
    if object["sourceTree"] as? String == "BUILT_PRODUCTS_DIR" { return }
    let location = (object["path"] as? String).map { directory.appendingPathComponent($0) } ?? directory
    if let children = object["children"] as? [String] {
        for child in children { resolve(child, at: location) }
    } else {
        precondition(FileManager.default.fileExists(atPath: location.path), "Missing \(location.path)")
        resolved[id] = location
    }
}
resolve(projectObject["mainGroup"] as! String, at: root)
let targets = (projectObject["targets"] as! [String]).map { objects[$0]! }
precondition(Set(targets.compactMap { $0["name"] as? String }) == ["FrameLabeler", "DownloadWidget", "FrameLabelerUITests"])
for target in targets {
    for id in target["buildPhases"] as! [String] {
        for child in objects[id]!["files"] as! [String] {
            let ref = objects[child]!["fileRef"] as! String
            precondition(resolved[ref] != nil || objects[ref]?["sourceTree"] as? String == "BUILT_PRODUCTS_DIR")
        }
    }
}
let app = targets.first { $0["name"] as? String == "FrameLabeler" }!
precondition(!(app["dependencies"] as! [String]).isEmpty, "Widget target dependency is missing.")
let embed = (app["buildPhases"] as! [String]).compactMap { objects[$0] }.first { $0["isa"] as? String == "PBXCopyFilesBuildPhase" }
precondition(embed?["dstSubfolderSpec"] as? String == "13" && !(embed?["files"] as! [String]).isEmpty)
let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: root.appendingPathComponent("FrameLabeler/Info.plist")), format: nil) as! [String: Any]
precondition(info["NSSupportsLiveActivities"] as? Bool == true)
precondition(info["NSAppTransportSecurity"] == nil, "Do not weaken ATS for background redirects.")
let scheme = try String(contentsOf: project.appendingPathComponent("xcshareddata/xcschemes/FrameLabeler.xcscheme"), encoding: .utf8)
precondition(scheme.contains("FrameLabelerUITests") && scheme.contains("000000000000000000000014"))
print("Project: App + embedded WidgetKit extension + UI tests, shared sources/scheme, Live Activity support and default ATS verified.")
