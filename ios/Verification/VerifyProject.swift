import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let project = root.appendingPathComponent("FrameLabeler.xcodeproj")
let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: project.appendingPathComponent("project.pbxproj")), format: nil) as! [String: Any]
let objects = plist["objects"] as! [String: [String: Any]]
let projectObject = objects[plist["rootObject"] as! String]!
let targetID = (projectObject["targets"] as! [String])[0]
let target = objects[targetID]!
let group = objects[projectObject["mainGroup"] as! String]!
var resolved = [String: URL]()
for id in group["children"] as! [String] {
    let subgroup = objects[id]!
    guard let path = subgroup["path"] as? String else { continue }
    for child in subgroup["children"] as! [String] {
        let file = root.appendingPathComponent(path).appendingPathComponent(objects[child]!["path"] as! String)
        precondition(FileManager.default.fileExists(atPath: file.path))
        resolved[child] = file
    }
}
for id in target["buildPhases"] as! [String] {
    for child in objects[id]!["files"] as! [String] {
        let ref = objects[child]!["fileRef"] as! String
        precondition(resolved.removeValue(forKey: ref) != nil)
    }
}
precondition(resolved.isEmpty)
let scheme = try String(contentsOf: project.appendingPathComponent("xcshareddata/xcschemes/FrameLabeler.xcscheme"), encoding: .utf8)
precondition(scheme.contains("BlueprintIdentifier=\"\(targetID)\""))
print("OpenStep project parsed and shared scheme, target sources and resources resolved.")
