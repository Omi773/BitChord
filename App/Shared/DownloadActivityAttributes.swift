import ActivityKit
import Foundation

@available(iOS 16.1, *)
struct DownloadActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var fraction: Double
        var downloadedBytes: Int64
        var totalBytes: Int64?
        var completedTracks: Int
        var totalTracks: Int

        var sizeDescription: String {
            guard let totalBytes, totalBytes > 0 else {
                return ByteCountFormatter.string(fromByteCount: downloadedBytes, countStyle: .file)
            }
            return "\(ByteCountFormatter.string(fromByteCount: downloadedBytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))"
        }
    }
}
