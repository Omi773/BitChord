import BitChordCore
import InnerTube
import XCTest
@testable import BitChord

/// The pure rules of DetailScreen.kt and LibraryScreen.kt: sorting, filtering, the header's two
/// lines, the running-time footer, and the Library shelves' pin / sort / five-card rules.
@MainActor
final class SortOptionsTests: XCTestCase {
    private let songs = CollectionsFixtures.playlistSongs

    /// PORTING.md "Sort options" done criterion: sorting a playlist by Title A–Z reorders it.
    func testSortingAPlaylistByTitleAToZReordersIt() {
        XCTAssertEqual(songs.sortedForDetail(.titleAsc).map(\.title), ["apple", "Mango", "Zebra"])
        XCTAssertEqual(songs.sortedForDetail(.titleDesc).map(\.title), ["Zebra", "Mango", "apple"])
        XCTAssertEqual(songs.sortedForDetail(.default).map(\.title), ["Zebra", "apple", "Mango"])
    }

    /// A catalogue row has no added date: its place in the playlist stands in for one, so newest
    /// first is the running order reversed; dated rows (downloads) sort by their date.
    func testDateAddedUsesTheRunningOrderUnlessRowsAreDated() {
        XCTAssertEqual(songs.sortedForDetail(.dateAddedDesc).map(\.videoId), ["p3", "p2", "p1"])
        XCTAssertEqual(songs.sortedForDetail(.dateAddedAsc).map(\.videoId), ["p1", "p2", "p3"])

        var dated = songs
        dated[0].localDateAddedSeconds = 300
        dated[1].localDateAddedSeconds = 100
        dated[2].localDateAddedSeconds = 200
        XCTAssertEqual(dated.sortedForDetail(.dateAddedDesc).map(\.videoId), ["p1", "p3", "p2"])
        XCTAssertEqual(dated.sortedForDetail(.dateAddedAsc).map(\.videoId), ["p2", "p3", "p1"])
    }

    /// The sort is kept per page, and the date row flips direction, landing on newest first.
    func testTheSortIsRememberedPerPageAndTheDateRowFlips() {
        let settings = makeTestSettings()
        settings.setDetailSongSort(.titleAsc, for: "VLPLa")
        XCTAssertEqual(settings.detailSongSort(for: "VLPLa"), .titleAsc)
        XCTAssertEqual(settings.detailSongSort(for: "VLPLb"), .default)
        XCTAssertEqual(SongSort.titleAsc.flippedDateDirection, .dateAddedDesc)
        XCTAssertEqual(SongSort.dateAddedDesc.flippedDateDirection, .dateAddedAsc)
        XCTAssertEqual(SongSort.dateAddedAsc.flippedDateDirection, .dateAddedDesc)
    }

    /// A Library grid sorts on the card title; pinned cards lead unless an explicit sort is chosen.
    func testALibraryGridSortsByTitleAndAnExplicitSortOutranksPins() {
        let shelf = HomeShelf(title: "Playlists", items: [
            CollectionsFixtures.card("VLb", "beta"), CollectionsFixtures.card("VLa", "Alpha"), CollectionsFixtures.card("VLc", "Gamma"),
        ])
        XCTAssertEqual(shelf.pinnedFirst(["VLc"]).items.map(\.title), ["Gamma", "beta", "Alpha"])
        XCTAssertEqual(shelf.pinnedFirst(["VLc"]).sortedForLibrary(.titleAsc).items.map(\.title), ["Alpha", "beta", "Gamma"])
        XCTAssertEqual(shelf.sortedForLibrary(.titleDesc).items.map(\.title), ["Gamma", "beta", "Alpha"])
        XCTAssertEqual(shelf.sortedForLibrary(.default).items.map(\.title), ["beta", "Alpha", "Gamma"])
    }
}

@MainActor
final class DetailPageLogicTests: XCTestCase {
    /// The filter keeps each row's place in the full list, so an album's track numbers stay the
    /// album's; it matches title, artist and album, ignoring case.
    func testFilteringKeepsTheReleasesOwnTrackNumbers() {
        let matches = CollectionsFixtures.albumSongs.matching("love")
        XCTAssertEqual(matches.map(\.offset), [2])
        XCTAssertEqual(matches.map(\.element.title), ["Digital Love"])
        XCTAssertEqual(CollectionsFixtures.albumSongs.matching("  ").count, 4)
        XCTAssertEqual(CollectionsFixtures.albumSongs.matching("DAFT").count, 4)
    }

    /// The page's track list is built once per change of its songs, sort or filter. The body
    /// runs again as the bar takes the title, as other pages fill in and as the queue moves on, and
    /// none of those may sort the release again.
    func testThePagesTrackListIsBuiltOncePerChangeOfWhatItIsBuiltFrom() {
        let memo = ViewMemo<DetailTrackList.Input, DetailTrackList>()
        var builds = 0
        func list(_ input: DetailTrackList.Input) -> DetailTrackList {
            memo.value(for: input) { input in
                builds += 1
                return DetailTrackList(input)
            }
        }
        let input = DetailTrackList.Input(songs: CollectionsFixtures.playlistSongs, suggested: [], sort: .titleAsc, query: "")
        XCTAssertEqual(list(input).rows.map(\.title), ["apple", "Mango", "Zebra"])
        XCTAssertEqual(list(input).rows.map(\.title), ["apple", "Mango", "Zebra"])
        XCTAssertEqual(builds, 1, "the same songs, sort and filter reuse the list")

        var filtered = input
        filtered.query = "an"
        let narrowed = list(filtered)
        XCTAssertEqual(narrowed.rows.map(\.title), ["Mango"])
        XCTAssertEqual(narrowed.numbers["p3"], 3, "a row keeps its place on the release through a sort and a filter")
        XCTAssertEqual(builds, 2)
    }

    func testDownloadedOnlyKeepsTheSortAndOriginalAlbumTrackNumbers() {
        let input = DetailTrackList.Input(
            songs: CollectionsFixtures.albumSongs,
            suggested: [],
            sort: .titleAsc,
            query: "",
            downloadedOnly: true,
            downloadedIDs: ["v1", "v4"]
        )
        let filtered = DetailTrackList(input)
        XCTAssertEqual(filtered.sorted.map(\.videoId), ["v2", "v4", "v3", "v1"])
        XCTAssertEqual(filtered.rows.map(\.videoId), ["v4", "v1"], "filter after sorting, without reordering")
        XCTAssertEqual(filtered.numbers["v4"], 4)
        XCTAssertEqual(filtered.numbers["v1"], 1)
        XCTAssertTrue(DetailTrackList(DetailTrackList.Input(
            songs: CollectionsFixtures.albumSongs, suggested: [], sort: .titleAsc, query: "",
            downloadedOnly: true, downloadedIDs: []
        )).rows.isEmpty)
    }

    /// "Album • Daft Punk • 2001" becomes the credit and "ALBUM • 2001 • 4 TRACKS", with the
    /// page's play time appended once its rows know theirs.
    func testTheSubtitleSplitsIntoTheCreditAndTheMetadataLine() {
        let lines = DetailText.headerLines(subtitle: "Album • Daft Punk • 2001", type: .album, trackCount: 4)
        XCTAssertEqual(lines.credit, "Daft Punk")
        XCTAssertTrue(lines.meta.hasPrefix("ALBUM • 2001 • "), lines.meta)
        XCTAssertTrue(lines.meta.contains("4"), lines.meta)

        let timed = DetailText.headerLines(subtitle: "Album • Daft Punk • 2001", type: .album, trackCount: 2,
                                           playtime: "41 min")
        XCTAssertEqual(timed.meta, "ALBUM • 2001 • 2 TRACKS • 41 MIN")

        let bare = DetailText.headerLines(subtitle: "Travis Scott", type: .playlist, trackCount: 0)
        XCTAssertEqual(bare.credit, "Travis Scott")
        XCTAssertEqual(bare.meta, L10n.playlist.uppercased(with: LanguageBundle.locale))
    }

    /// DetailScreen.kt's `playtime`: the rows' durations summed, "41 min" under an hour and
    /// "1h 25m" over it, and nothing at all when no row carries a duration.
    func testThePlaytimeIsTheRowsDurationsSummedOrNothing() {
        XCTAssertEqual(DetailText.seconds("3:45"), 225)
        XCTAssertEqual(DetailText.seconds("1:02:33"), 3753)
        XCTAssertEqual(DetailText.seconds("live"), 0)
        XCTAssertEqual(CollectionsFixtures.albumSongs.playtime, "17 min")

        let underAnHour = [
            CollectionsFixtures.song("a", "A", duration: "20:30"),
            CollectionsFixtures.song("b", "B", duration: "20:30"),
        ]
        XCTAssertEqual(underAnHour.playtime, "41 min")

        let overAnHour = [
            CollectionsFixtures.song("a", "A", duration: "42:30"),
            CollectionsFixtures.song("b", "B", duration: "42:30"),
        ]
        XCTAssertEqual(overAnHour.playtime, "1h 25m")

        XCTAssertNil([Song(videoId: "x", title: "x", artist: "")].playtime)
    }

    func testShareLinksAreYouTubeMusicsOwn() {
        XCTAssertEqual(DetailText.shareURL(browseId: "VLPLabc", type: .playlist)?.absoluteString, "https://music.youtube.com/playlist?list=PLabc")
        XCTAssertEqual(DetailText.shareURL(browseId: "MPREb_x", type: .album)?.absoluteString, "https://music.youtube.com/browse/MPREb_x")
        XCTAssertEqual(DetailText.shareURL(videoId: "abc")?.absoluteString, "https://music.youtube.com/watch?v=abc")
        XCTAssertEqual(DetailText.leadingNumber("9.8M subscribers"), "9.8M")
    }
}

@MainActor
final class LibraryShelfLogicTests: XCTestCase {
    func testLibrarySearchMatchesTitlesAndCreatorsAndRetainsSectionContext() {
        let albums = HomeShelf(title: "Albums", items: [
            ShelfItem(title: "Discovery", subtitle: "Daft Punk", thumbnailUrl: nil, videoId: nil, browseId: "MPREb_discovery"),
            ShelfItem(title: "Björk", subtitle: "Debut", thumbnailUrl: nil, videoId: nil, browseId: "MPREb_debut"),
        ], subtitle: "Saved albums")

        let byCreator = LibrarySearch("  DAFT PUNK ").filter(albums)
        XCTAssertEqual(byCreator.title, "Albums")
        XCTAssertEqual(byCreator.subtitle, "Saved albums")
        XCTAssertEqual(byCreator.items.map { $0.title }, ["Discovery"])
        XCTAssertEqual(LibrarySearch("bjork").filter(albums).items.map { $0.title }, ["Björk"], "diacritics are ignored")
        XCTAssertEqual(LibrarySearch("  ").filter(albums).items, albums.items, "a blank query leaves the shelf unchanged")
        XCTAssertEqual(LibrarySearch("not found").matchingCount(in: [albums]), 0, "zero matches trigger the empty state")
    }

    func testLibrarySearchMatchesOnDeviceSongsByTitleAndArtist() {
        let songs = [
            Song(videoId: "one", title: "Hyperballad", artist: "Björk"),
            Song(videoId: "two", title: "Nude", artist: "Radiohead"),
        ]

        XCTAssertEqual(LibrarySearch("  bjork ").filter(songs).map(\.videoId), ["one"])
        XCTAssertEqual(LibrarySearch("NUDE").filter(songs).map(\.videoId), ["two"])
        XCTAssertEqual(LibrarySearch("not found").filter(songs), [])
        XCTAssertEqual(LibrarySearch(" ").filter(songs), songs)
    }

    func testLibrarySortOrdersShelfRowsAndOnDeviceSongs() {
        let playlists = HomeShelf(title: "Playlists", items: [
            CollectionsFixtures.card("VLb", "Beta"), CollectionsFixtures.card("VLa", "Alpha"),
            CollectionsFixtures.card("VLc", "Gamma"),
        ])
        let byTitle = playlists.sortedForLibrary(.titleAsc)
        XCTAssertEqual(byTitle.items.map(\.title), ["Alpha", "Beta", "Gamma"])
        XCTAssertEqual(byTitle.pinnedFirst(["VLc", "VLa"]).items.map(\.title), ["Gamma", "Alpha", "Beta"])
        XCTAssertEqual(playlists.sortedForLibrary(.dateAdded).items.map(\.title), ["Beta", "Alpha", "Gamma"],
                       "sections without item timestamps retain the service's date order")

        var songs = [
            Song(videoId: "old", title: "Old", artist: "A"),
            Song(videoId: "new", title: "New", artist: "A"),
            Song(videoId: "middle", title: "Middle", artist: "A"),
        ]
        songs[0].localDateAddedSeconds = 10
        songs[1].localDateAddedSeconds = 30
        songs[2].localDateAddedSeconds = 20
        XCTAssertEqual(songs.sortedForLibrary(.dateAdded).map(\.videoId), ["new", "middle", "old"])
        XCTAssertEqual(songs.sortedForLibrary(.titleAsc).map(\.videoId), ["middle", "new", "old"])
    }

    func testSelectingVisibleLibrarySongsPreservesHiddenSelections() {
        let hidden = CollectionsFixtures.song("hidden", "Hidden")
        let visible = [
            CollectionsFixtures.song("visible-a", "Visible A"),
            CollectionsFixtures.song("visible-b", "Visible B"),
        ]
        let filtered = LibrarySearch("visible").filter([hidden] + visible)
        let existing = Set([hidden.videoId, visible[0].videoId])

        XCTAssertEqual(filtered.map(\.videoId), visible.map(\.videoId), "the active query supplies only visible rows")
        XCTAssertFalse(LibrarySongSelection.allVisibleSongsSelected(filtered, selectedIDs: existing))
        let selected = LibrarySongSelection.selectingVisibleSongs(filtered, selectedIDs: existing)
        XCTAssertEqual(selected, Set([hidden.videoId, visible[0].videoId, visible[1].videoId]))
        XCTAssertTrue(LibrarySongSelection.allVisibleSongsSelected(filtered, selectedIDs: selected))
        XCTAssertFalse(LibrarySongSelection.allVisibleSongsSelected([], selectedIDs: selected))
    }

    func testSelectingVisibleLibraryAlbumsPreservesSelectionsHiddenByTheActiveFilters() {
        let visibleIDs = ["visible-album-a", "visible-album-b"]
        let existing = Set(["hidden-album", "visible-album-a"])

        XCTAssertFalse(LibraryAlbumSelection.allVisibleAlbumsSelected(visibleIDs, selectedIDs: existing))
        let selected = LibraryAlbumSelection.selectingVisibleAlbums(visibleIDs, selectedIDs: existing)
        XCTAssertEqual(selected, Set(["hidden-album", "visible-album-a", "visible-album-b"]))
        XCTAssertTrue(LibraryAlbumSelection.allVisibleAlbumsSelected(visibleIDs, selectedIDs: selected))
        XCTAssertFalse(LibraryAlbumSelection.allVisibleAlbumsSelected([], selectedIDs: selected))
        XCTAssertEqual(LibraryAlbumSelection.selectingVisibleAlbums([], selectedIDs: selected), selected)
    }

    func testPinnedPlaylistsComeFirstInPinOrder() {
        let shelf = HomeShelf(title: "Playlists", items: [
            CollectionsFixtures.card("VLLM", "Liked Music"), CollectionsFixtures.card("VL1", "One"),
            CollectionsFixtures.card("VL2", "Two"), CollectionsFixtures.card("VL3", "Three"),
        ])
        XCTAssertEqual(shelf.pinnedFirst(["VL3", "VL1"]).items.map(\.browseId), ["VL3", "VL1", "VLLM", "VL2"])
        XCTAssertEqual(shelf.pinnedFirst(["VLgone"]).items.map(\.browseId), ["VLLM", "VL1", "VL2", "VL3"])
    }

    /// The On device shelf: the two device folders, the two shares (saying whether they are set
    /// up), each playlist downloaded whole, then each playlist kept on this device.
    func testOnDeviceDateAddedSortsDownloadedAndKeptPlaylists() {
        let shelf = LibraryShelves.onDevice(
            settings: makeTestSettings(),
            downloadedPlaylists: [
                .init(id: "new", title: "New download", playlist: true, videoIds: ["new-song"]),
                .init(id: "old", title: "Old download", playlist: true, videoIds: ["old-song"]),
            ],
            devicePlaylists: [DevicePlaylist(id: "sp_local_200", title: "Kept", songs: [])],
            sort: .dateAdded,
            trackAddedDates: ["new-song": 300, "old-song": 100]
        )
        XCTAssertEqual(shelf.items.suffix(3).map(\.title), ["New download", "Kept", "Old download"])
    }

    func testTheOnDeviceShelfListsTheFoldersSharesAndDownloadedPlaylists() {
        let settings = makeTestSettings()
        let kept = DevicePlaylist(id: "sp_local_2", title: "Kept", songs: [
            Song(videoId: "a", title: "A", artist: ""), Song(videoId: "b", title: "B", artist: "", thumbnailUrl: "https://img/b"),
        ])
        let shelf = LibraryShelves.onDevice(settings: settings, downloadedPlaylists: [
            .init(id: "VLPLx", title: "Road trip", subtitle: "", playlist: true, videoIds: ["a"]),
        ], devicePlaylists: [kept])
        XCTAssertEqual(shelf.items.map(\.browseId), [LocalBrowseID.downloads, LocalBrowseID.all, LocalBrowseID.offlineBackup,
                                                     LocalBrowseID.webDAV, LocalBrowseID.smb, LocalBrowseID.playlistPrefix + "VLPLx",
                                                     LocalBrowseID.devicePlaylistPrefix + "2"])
        XCTAssertEqual(shelf.items[3].subtitle, L10n.webdavNotConfigured)
        XCTAssertEqual(shelf.items[5].subtitle, L10n.downloadedPlaylist)
        XCTAssertEqual(shelf.items[6].title, "Kept")
        XCTAssertEqual(shelf.items[6].subtitle, L10n.localPlaylistSubtitle(2))
        XCTAssertEqual(shelf.items[6].thumbnailUrl, "https://img/b")
        // Card → destination: each On device card opens its own page, and the Local music card
        // (`local:all`) opens Local music, not the Downloads folder.
        let destinations: [(browseId: String, route: AppRoute)] = [
            (shelf.items[0].browseId!, .downloads),
            (shelf.items[1].browseId!, .localMusic),
            (shelf.items[2].browseId!, .offlineBackup),
            (shelf.items[3].browseId!, .networkLibrary(.webDAV)),
            (shelf.items[4].browseId!, .networkLibrary(.smb)),
        ]
        for (browseId, route) in destinations {
            XCTAssertEqual(AppRoute.browse(browseId), route, "\(browseId) opens \(route)")
        }
    }

    func testTheGridFitsTwoToFiveColumns() {
        XCTAssertEqual(CollectionsMetrics.gridColumns(available: 361), 2)
        XCTAssertEqual(CollectionsMetrics.gridColumns(available: 700), 4)
        XCTAssertEqual(CollectionsMetrics.gridColumns(available: 2000), 5)
        XCTAssertEqual(CollectionsMetrics.gridColumns(available: 100), 2)
    }

    func testAlbumCompletionFilterMatchesResolvedTrackDownloadCounts() {
        let tracks = ["track-a", "track-b", "track-c"]

        XCTAssertTrue(LibraryAlbumCompletionFilter.all.matches(trackIDs: nil, downloadedTrackIDs: []))
        XCTAssertTrue(LibraryAlbumCompletionFilter.complete.matches(
            trackIDs: tracks, downloadedTrackIDs: ["track-a", "track-b", "track-c", "unrelated"]
        ))
        XCTAssertTrue(LibraryAlbumCompletionFilter.partiallyDownloaded.matches(
            trackIDs: tracks, downloadedTrackIDs: ["track-b"]
        ))
        XCTAssertTrue(LibraryAlbumCompletionFilter.notDownloaded.matches(trackIDs: tracks, downloadedTrackIDs: []))
        XCTAssertFalse(LibraryAlbumCompletionFilter.complete.matches(trackIDs: nil, downloadedTrackIDs: []))
        XCTAssertFalse(LibraryAlbumCompletionFilter.partiallyDownloaded.matches(trackIDs: [], downloadedTrackIDs: []))
        XCTAssertFalse(LibraryAlbumCompletionFilter.notDownloaded.matches(trackIDs: nil, downloadedTrackIDs: []))
    }

    func testAlbumDownloadCountSortsBothWaysAndKeepsOriginalOrderForTies() {
        let items = [
            CollectionsFixtures.card("album-a", "Album A"),
            CollectionsFixtures.card("album-b", "Album B"),
            CollectionsFixtures.card("album-c", "Album C"),
            CollectionsFixtures.card("album-d", "Album D"),
        ]
        let counts = ["album-a": 2, "album-b": 0, "album-c": 2]

        XCTAssertEqual(
            LibraryCategoryData.sorted(items, by: .downloadCountAscending, downloadedTrackCounts: counts).compactMap(\.browseId),
            ["album-b", "album-d", "album-a", "album-c"]
        )
        XCTAssertEqual(
            LibraryCategoryData.sorted(items, by: .downloadCountDescending, downloadedTrackCounts: counts).compactMap(\.browseId),
            ["album-a", "album-c", "album-b", "album-d"]
        )
        XCTAssertEqual(LibraryCategorySort.options(for: .albums), LibraryCategorySort.allCases)
        XCTAssertFalse(LibraryCategorySort.options(for: .songs).contains(.downloadCountAscending))
        XCTAssertFalse(LibraryCategorySort.options(for: .playlists).contains(.downloadCountDescending))
    }

    func testLibraryCategoryConfigurationDefaultsToTheConfiguredVisibleOrder() {
        let configuration = LibraryCategoryConfiguration(serialized: LibraryCategoryConfiguration.defaultValue)
        XCTAssertEqual(configuration.visibleOrder, [.playlists, .artists, .albums, .songs])
        XCTAssertEqual(configuration.serialized, LibraryCategoryConfiguration.defaultValue)
    }

    func testLibraryCategoryConfigurationPersistsVisibilityAndReordering() {
        var configuration = LibraryCategoryConfiguration(serialized: LibraryCategoryConfiguration.defaultValue)
        configuration.setVisible(true, for: .downloaded)
        configuration.move(from: IndexSet(integer: 1), to: 4)

        XCTAssertEqual(configuration.visibleOrder, [.playlists, .albums, .songs, .artists, .downloaded])
        XCTAssertEqual(configuration.serialized, "playlists,albums,songs,artists,downloaded")
    }

    func testLibraryCategoryConfigurationKeepsHiddenCategoriesAndAddsNewOnes() {
        let configuration = LibraryCategoryConfiguration(serialized: "songs,!artists,unknown")
        XCTAssertEqual(configuration.visibleOrder, [.songs, .playlists, .albums, .downloaded])
        XCTAssertEqual(configuration.serialized, "songs,!artists,playlists,albums,downloaded")
    }
}
