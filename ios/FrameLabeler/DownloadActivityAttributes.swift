import ActivityKit
import Foundation

struct DownloadActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: String
        var received: Int64
        var expected: Int64?
        var updated: Date
        var fraction: Double? {
            guard let expected, expected > 0 else { return nil }
            return min(1, max(0, Double(received) / Double(expected)))
        }
        var bytes: String {
            let done = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
            guard let expected, expected > 0 else { return "\(done) · 总量未知" }
            return "\(done) / \(ByteCountFormatter.string(fromByteCount: expected, countStyle: .file))"
        }
    }
    var downloadID: UUID
    var part: Int
    var deepLink: URL { URL(string: "belveth-labeler://download/\(downloadID.uuidString)")! }
}
