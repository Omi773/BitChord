import BitChordCore
import Downloads
import Foundation
import InnerTube

/// The configurable sections shown at the top level of the Library.
enum LibraryCategory: String, CaseIterable, Hashable, Identifiable {
    case playlists
    case artists
    case albums
    case songs
    case downloaded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playlists: return L10n.playlists
        case .artists: return L10n.artists
        case .albums: return L10n.albums
        case .songs: return L10n.songs
        case .downloaded: return "Downloaded"
        }
    }

    var symbol: String {
        switch self {
        case .playlists: return "music.note.list"
        case .artists: return "music.mic"
        case .albums: return "square.stack"
        case .songs: return "music.note"
        case .downloaded: return "arrow.down.circle"
        }
    }

    var emptyMessage: String {
        switch self {
        case .playlists: return "Playlists you save or create will appear here."
        case .artists: return "Artists you follow will appear here."
        case .albums: return "Albums you add to your library will appear here."
        case .songs: return "Songs you add or download to your library will appear here."
        case .downloaded: return "Songs you download to this device will appear here."
        }
    }

    var fallbackBrowseType: BrowseType {
        switch self {
        case .playlists: return .playlist
        case .artists: return .artist
        case .albums: return .album
        case .songs, .downloaded: return .other
        }
    }
}

enum LibraryCategorySort: String, CaseIterable, Identifiable {
    case recentlyAdded
    case title
    case artist
    case downloadCountAscending
    case downloadCountDescending

    var id: String { rawValue }

    var label: String {
        switch self {
        case .recentlyAdded: return "Recently Added"
        case .title: return "Title"
        case .artist: return L10n.artist
        case .downloadCountAscending: return "Downloaded Tracks (Ascending)"
        case .downloadCountDescending: return "Downloaded Tracks (Descending)"
        }
    }

    static func options(for category: LibraryCategory) -> [LibraryCategorySort] {
        guard category != .albums else { return allCases }
        return allCases.filter { $0 != .downloadCountAscending && $0 != .downloadCountDescending }
    }
}

/// The persisted order also records hidden categories with a leading `!`.
struct LibraryCategoryConfiguration: Equatable {
    static let defaultValue = "playlists,artists,albums,songs,!downloaded"

    private(set) var order: [LibraryCategory]
    private(set) var visible: Set<LibraryCategory>

    init(serialized: String) {
        var order: [LibraryCategory] = []
        var visible = Set<LibraryCategory>()
        for token in serialized.split(separator: ",") {
            let hidden = token.first == "!"
            let name = hidden ? token.dropFirst() : token[...]
            guard let category = LibraryCategory(rawValue: String(name)), !order.contains(category) else { continue }
            order.append(category)
            if !hidden { visible.insert(category) }
        }
        for category in LibraryCategory.allCases where !order.contains(category) {
            order.append(category)
            if category != .downloaded { visible.insert(category) }
        }
        self.order = order
        self.visible = visible
    }

    var visibleOrder: [LibraryCategory] { order.filter(visible.contains) }

    var serialized: String {
        order.map { (visible.contains($0) ? "" : "!") + $0.rawValue }.joined(separator: ",")
    }

    mutating func setVisible(_ isVisible: Bool, for category: LibraryCategory) {
        if isVisible { visible.insert(category) } else { visible.remove(category) }
    }

    mutating func move(from offsets: IndexSet, to destination: Int) {
        let moving = offsets.sorted().map { order[$0] }
        for offset in offsets.sorted(by: >) { order.remove(at: offset) }
        let adjustedDestination = max(0, destination - offsets.filter { $0 < destination }.count)
        for (index, category) in moving.enumerated() {
            order.insert(category, at: min(adjustedDestination + index, order.count))
        }
    }
}

enum LibrarySongSelection {
    static func allVisibleSongsSelected(_ visibleSongs: [Song], selectedIDs: Set<String>) -> Bool {
        !visibleSongs.isEmpty && visibleSongs.allSatisfy { selectedIDs.contains($0.videoId) }
    }

    static func selectingVisibleSongs(_ visibleSongs: [Song], selectedIDs: Set<String>) -> Set<String> {
        selectedIDs.union(visibleSongs.map(\.videoId))
    }
}

enum LibraryAlbumSelection {
    static func allVisibleAlbumsSelected(_ visibleAlbumIDs: [String], selectedIDs: Set<String>) -> Bool {
        !visibleAlbumIDs.isEmpty && visibleAlbumIDs.allSatisfy { selectedIDs.contains($0) }
    }

    static func selectingVisibleAlbums(_ visibleAlbumIDs: [String], selectedIDs: Set<String>) -> Set<String> {
        selectedIDs.union(visibleAlbumIDs)
    }
}

enum LibraryAlbumDownloadSelection {
    static func missingTracks(from songs: [Song], downloadedIDs: Set<String>) -> [Song] {
        songs.filter { !downloadedIDs.contains($0.videoId) }
    }

    static func hasMissingTracks(_ trackIDs: [String], downloadedIDs: Set<String>) -> Bool {
        trackIDs.contains { !downloadedIDs.contains($0) }
    }
}

struct LibraryAlbumDownloadProgress: Equatable {
    let completed: Int
    let total: Int

    static func current(
        trackIDs: [String],
        downloadedIDs: Set<String>,
        activeDownloads: [String: DownloadState]
    ) -> LibraryAlbumDownloadProgress? {
        let albumTrackIDs = Set(trackIDs)
        guard !albumTrackIDs.isEmpty,
              albumTrackIDs.contains(where: { activeDownloads[$0]?.isInFlight == true }) else { return nil }
        return LibraryAlbumDownloadProgress(
            completed: albumTrackIDs.intersection(downloadedIDs).count,
            total: albumTrackIDs.count
        )
    }
}

enum LibraryAlbumCompletionFilter: String, CaseIterable, Identifiable {
    case all
    case complete
    case partiallyDownloaded
    case notDownloaded

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All Albums"
        case .complete: return "Complete"
        case .partiallyDownloaded: return "Partially Downloaded"
        case .notDownloaded: return "Not Downloaded"
        }
    }

    func matches(trackIDs: [String]?, downloadedTrackIDs: Set<String>) -> Bool {
        guard self != .all, let trackIDs else { return self == .all }
        let albumTrackIDs = Set(trackIDs)
        guard !albumTrackIDs.isEmpty else { return false }
        let downloadedCount = albumTrackIDs.intersection(downloadedTrackIDs).count
        switch self {
        case .all: return true
        case .complete: return downloadedCount == albumTrackIDs.count
        case .partiallyDownloaded: return downloadedCount > 0 && downloadedCount < albumTrackIDs.count
        case .notDownloaded: return downloadedCount == 0
        }
    }
}

enum LibraryCategoryData {
    static func browseItems(for category: LibraryCategory, page: LibraryPage?, devicePlaylists: [DevicePlaylist]) -> [ShelfItem] {
        guard category == .playlists || category == .artists || category == .albums else { return [] }
        var items = (page?.shelves ?? []).filter { shelfMatches($0.title, category: category) }.flatMap(\.items)

        if category == .playlists {
            if let page, !page.likedSongs.isEmpty,
               !items.contains(where: { $0.browseId == YTMusicRepository.likedMusicBrowseId }) {
                items.insert(ShelfItem(title: "Liked Music", subtitle: L10n.songCountPlural(page.likedSongs.count),
                                       thumbnailUrl: page.likedSongs.first?.thumbnailUrl, videoId: nil,
                                       browseId: YTMusicRepository.likedMusicBrowseId), at: 0)
            }
            items += LibraryShelves.cards(devicePlaylists)
        }

        var seen = Set<String>()
        return items.filter { item in
            guard let browseId = item.browseId else { return true }
            return seen.insert(browseId).inserted
        }
    }

    static func songs(from page: LibraryPage?) -> [Song] {
        var seen = Set<String>()
        return ((page?.likedSongs ?? []) + (page?.librarySongs ?? [])).filter { seen.insert($0.videoId).inserted }
    }

    static func sorted(
        _ items: [ShelfItem],
        by sort: LibraryCategorySort,
        downloadedTrackCounts: [String: Int] = [:]
    ) -> [ShelfItem] {
        if sort == .recentlyAdded { return items }
        if sort == .downloadCountAscending || sort == .downloadCountDescending {
            return items.enumerated().sorted { lhs, rhs in
                let left = downloadedTrackCounts[lhs.element.browseId ?? ""] ?? 0
                let right = downloadedTrackCounts[rhs.element.browseId ?? ""] ?? 0
                if left == right { return lhs.offset < rhs.offset }
                return sort == .downloadCountAscending ? left < right : left > right
            }.map(\.element)
        }
        return items.enumerated().sorted { lhs, rhs in
            let left = sort == .title ? lhs.element.title : lhs.element.subtitle
            let right = sort == .title ? rhs.element.title : rhs.element.subtitle
            let comparison = left.localizedStandardCompare(right)
            if comparison == .orderedSame {
                let titleOrder = lhs.element.title.localizedStandardCompare(rhs.element.title)
                return titleOrder == .orderedSame ? lhs.offset < rhs.offset : titleOrder == .orderedAscending
            }
            return comparison == .orderedAscending
        }.map(\.element)
    }

    static func sorted(_ songs: [Song], by sort: LibraryCategorySort) -> [Song] {
        switch sort {
        case .recentlyAdded, .downloadCountAscending, .downloadCountDescending:
            return songs.enumerated().sorted { lhs, rhs in
                let left = lhs.element.localDateAddedSeconds ?? .min
                let right = rhs.element.localDateAddedSeconds ?? .min
                return left == right ? lhs.offset < rhs.offset : left > right
            }.map(\.element)
        case .title:
            return songs.enumerated().sorted { lhs, rhs in
                let order = lhs.element.title.localizedStandardCompare(rhs.element.title)
                return order == .orderedSame ? lhs.offset < rhs.offset : order == .orderedAscending
            }.map(\.element)
        case .artist:
            return songs.enumerated().sorted { lhs, rhs in
                let order = lhs.element.artist.localizedStandardCompare(rhs.element.artist)
                if order == .orderedSame {
                    let titleOrder = lhs.element.title.localizedStandardCompare(rhs.element.title)
                    return titleOrder == .orderedSame ? lhs.offset < rhs.offset : titleOrder == .orderedAscending
                }
                return order == .orderedAscending
            }.map(\.element)
        }
    }

    private static func shelfMatches(_ title: String, category: LibraryCategory) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch category {
        case .playlists: return name == "playlists"
        case .artists: return name == "artists" || name == "subscriptions"
        case .albums: return name == "albums" || name == "singles" || name == "singles & eps" || name == "singles and eps"
        case .songs, .downloaded: return false
        }
    }
}
