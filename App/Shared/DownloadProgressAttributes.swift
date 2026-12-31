import ActivityKit

/// The small, transferable state shown while a Downloads queue is active.
struct DownloadProgressAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var finishedCount: Int
        var failedCount: Int
        var totalCount: Int
        var progressPercent: Int
        var currentTrackTitle: String
        var currentTrackArtist: String
    }
}
