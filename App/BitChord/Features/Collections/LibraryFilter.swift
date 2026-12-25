import BitChordCore

/// The Library's visible collection category. Filtering only removes shelves or cards; it never
/// changes their incoming order.
enum LibraryFilter: String, CaseIterable, Identifiable {
    case all
    case albums
    case artists
    case playlists
    case downloaded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L10n.tr("library_filter_all")
        case .albums: return L10n.albums
        case .artists: return L10n.artists
        case .playlists: return L10n.playlists
        case .downloaded: return L10n.downloaded
        }
    }
}

enum LibraryShelfFilter {
    static func apply(_ shelves: [HomeShelf], filter: LibraryFilter, query: String,
                      downloadedBrowseIDs: Set<String> = []) -> [HomeShelf] {
        let candidates: [HomeShelf]
        switch filter {
        case .all:
            candidates = shelves
        case .albums:
            candidates = shelves.filter { isShelf($0, named: "albums") }
        case .artists:
            candidates = shelves.filter { isShelf($0, named: "artists") }
        case .playlists:
            candidates = shelves.filter { isShelf($0, named: "playlists") }
        case .downloaded:
            candidates = shelves.filter { isShelf($0, named: "on device") }.map { shelf in
                var copy = shelf
                copy.items = shelf.items.filter { item in
                    item.browseId == LocalBrowseID.downloads || item.browseId.map(downloadedBrowseIDs.contains) == true
                }
                return copy
            }
        }

        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return candidates.compactMap { shelf in
            var copy = shelf
            if !needle.isEmpty {
                copy.items = shelf.items.filter { item in
                    item.title.localizedCaseInsensitiveContains(needle)
                        || item.subtitle.localizedCaseInsensitiveContains(needle)
                }
            }
            return copy.items.isEmpty ? nil : copy
        }
    }

    private static func isShelf(_ shelf: HomeShelf, named name: String) -> Bool {
        shelf.title.trimmingCharacters(in: .whitespacesAndNewlines).localizedCaseInsensitiveCompare(name) == .orderedSame
            || localizedLibraryShelfTitle(shelf.title).localizedCaseInsensitiveCompare(name) == .orderedSame
            || localizedLibraryShelfTitle(shelf.title).localizedCaseInsensitiveCompare(label(for: name)) == .orderedSame
    }

    private static func label(for name: String) -> String {
        switch name {
        case "albums": return L10n.albums
        case "artists": return L10n.artists
        case "playlists": return L10n.playlists
        default: return name
        }
    }
}
