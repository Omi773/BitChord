import BitChordCore
import Downloads
import SwiftUI
import XCTest
@testable import BitChord

/// PORTING §2.6 "Downloads screen": Songs / Artists / Albums tabs, search, sort, and multi-select
/// delete that frees the storage.
@MainActor
final class DownloadsScreenTests: XCTestCase {
    /// The done criterion: select three downloads, delete them, and the storage is freed.
    func testSelectingThreeDownloadsAndDeletingThemFreesTheirStorage() async throws {
        let library = makeTestDownloadLibrary(self)
        let songs = try await importTones(4, into: library, test: self)
        let service = FakeDownloadsService(library: library)
        let before = library.storageUsage()
        let files = songs.compactMap { $0.localUri.flatMap(URL.init(string:)) }
        XCTAssertEqual(files.count, 4)
        XCTAssertTrue(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        let state = LocalMusicState(isDownloads: true)
        let listed = service.songs(in: .downloads)
        // Hold the first row to start selecting, then tap two more.
        XCTAssertTrue(state.hold(listed[0], fromDrillDown: false))
        XCTAssertTrue(state.tap(listed[1]))
        XCTAssertTrue(state.tap(listed[2]))
        XCTAssertTrue(state.isSelecting)
        let chosen = state.takeSelection(from: listed)
        XCTAssertEqual(chosen.count, 3)
        XCTAssertFalse(state.isSelecting, "Delete clears the selection bar")

        let deletion = service.delete(chosen.map(\.videoId))
        XCTAssertEqual(deletion.deletedFiles, 3)
        XCTAssertGreaterThan(deletion.freedBytes, 0)
        let after = library.storageUsage()
        XCTAssertEqual(before.totalBytes - after.totalBytes, deletion.freedBytes, "the space reported is the space freed")
        XCTAssertEqual(service.songs(in: .downloads).map(\.videoId), listed.filter { !chosen.contains($0) }.map(\.videoId))
        for song in chosen {
            let file = try XCTUnwrap(song.localUri.flatMap(URL.init(string:)))
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "\(file.lastPathComponent) is gone")
        }
    }

    func testTheTabsGroupSortAndFilterTheFolder() {
        let songs = [
            DownloadsFixtures.song("a", "Instant Crush", album: "Random Access Memories", added: 30),
            DownloadsFixtures.song("b", "Get Lucky", album: "Random Access Memories", added: 10),
            DownloadsFixtures.song("c", "Blinding Lights", artist: "The Weeknd", album: "After Hours", added: 20),
            DownloadsFixtures.song("d", "Loose single", artist: "The Weeknd", added: 5),
        ]
        let byTitle = LocalMusicListing(songs: songs, collections: [], sort: .titleAsc, query: "")
        XCTAssertEqual(byTitle.songs.map(\.title), ["Blinding Lights", "Get Lucky", "Instant Crush", "Loose single"])
        XCTAssertEqual(byTitle.artists.map(\.name), ["Daft Punk", "The Weeknd"])
        // A track with no album tag belongs to the Songs tab alone.
        XCTAssertEqual(byTitle.albums.map(\.title), ["After Hours", "Random Access Memories"])

        let newest = LocalMusicListing(songs: songs, collections: [], sort: .dateAdded, query: "")
        XCTAssertEqual(newest.songs.map(\.videoId), ["a", "c", "b", "d"])

        let filtered = LocalMusicListing(songs: songs, collections: [], sort: .titleAsc, query: "weeknd")
        XCTAssertEqual(filtered.songs.map(\.videoId), ["c", "d"], "songs match on the artist too")
        XCTAssertEqual(filtered.artists.map(\.name), ["The Weeknd"])
        XCTAssertEqual(filtered.albums.map(\.title), ["After Hours"], "albums match on their artist")

        // A release downloaded whole leads, and claims its tag grouping.
        let ram = DownloadedCollection(id: "MPREb_1", title: "Random Access Memories", subtitle: "Daft Punk",
                                       thumbnailUrl: "https://example.com/ram.jpg", playlist: false, songs: [songs[1], songs[0]])
        let withRelease = LocalMusicListing(songs: songs, collections: [ram], sort: .titleAsc, query: "")
        XCTAssertEqual(withRelease.albums.map(\.key), ["asked:MPREb_1", "tagged:After Hours"])
        XCTAssertEqual(albumCredit(withRelease.albums[0]), "Daft Punk · " + L10n.songCountPlural(2))
        let pinned = LocalMusicListing(songs: songs, collections: [ram], sort: .titleAsc, query: "",
                                       pinnedAlbumKeys: ["tagged:After Hours"])
        XCTAssertEqual(pinned.albums.map(\.key), ["tagged:After Hours", "asked:MPREb_1"])
    }

    func testDownloadsSortMenuKeepsTrackAndAlbumOrdersSeparate() async throws {
        let library = makeTestDownloadLibrary(self)
        _ = try await importTones(1, into: library, test: self)
        let service = FakeDownloadsService(library: library)
        let (model, _) = makeDownloadsTestModel(self, service: service)
        let controller = await host(DownloadsScreen(), model: model, settle: 0.8)

        let menu = await controller.view.control(identifier: "downloads.sort", label: L10n.sortMusic)
        XCTAssertTrue(try XCTUnwrap(menu, "the Downloads sort menu is missing").accessibilityActivate())
        let option = await controller.view.control(identifier: "", label: DownloadsText.largestFilesFirst)
        XCTAssertTrue(try XCTUnwrap(option, "the largest-files-first option is missing").accessibilityActivate())
        XCTAssertEqual(model.settings.downloadedMusicSort, .sizeDesc)

        let reopened = await controller.view.control(identifier: "downloads.sort", label: L10n.sortMusic)
        XCTAssertTrue(try XCTUnwrap(reopened).accessibilityActivate())
        let largestAlbums = await controller.view.control(identifier: "", label: DownloadsText.largestAlbumsFirst)
        XCTAssertTrue(try XCTUnwrap(largestAlbums, "the largest-albums-first option is missing").accessibilityActivate())
        XCTAssertEqual(model.settings.downloadedAlbumSort, .sizeDesc)
        XCTAssertEqual(model.settings.downloadedMusicSort, .sizeDesc, "album ordering does not change track ordering")

        let openedAgain = await controller.view.control(identifier: "downloads.sort", label: L10n.sortMusic)
        XCTAssertTrue(try XCTUnwrap(openedAgain).accessibilityActivate())
        let smallestAlbums = await controller.view.control(identifier: "", label: DownloadsText.smallestAlbumsFirst)
        XCTAssertTrue(try XCTUnwrap(smallestAlbums, "the smallest-albums-first option is missing").accessibilityActivate())
        XCTAssertEqual(model.settings.downloadedAlbumSort, .sizeAsc)
    }

    func testExplicitOnlyFilterPreservesSearchAndSortAndKeepsMixedAlbums() {
        var explicitBeta = DownloadsFixtures.song("explicit-b", "Beta", album: "Shared Release")
        explicitBeta.isExplicit = true
        var explicitZulu = DownloadsFixtures.song("explicit-z", "Zulu", album: "Shared Release")
        explicitZulu.isExplicit = true
        let cleanShared = DownloadsFixtures.song("clean-shared", "Alpha", album: "Shared Release")
        let cleanAlbum = DownloadsFixtures.song("clean-album", "Solo", album: "Clean Release")
        let songs = [explicitBeta, explicitZulu, cleanShared, cleanAlbum]

        let unfiltered = LocalMusicListing(songs: songs, collections: [], sort: .titleAsc, query: "")
        XCTAssertEqual(unfiltered.songs.count, songs.count, "the filter is off by default")

        let filtered = LocalMusicListing(songs: songs, collections: [], sort: .titleDesc, query: "Shared", explicitOnly: true)
        XCTAssertEqual(filtered.songs.map(\.videoId), ["explicit-z", "explicit-b"], "search and selected sort still apply")
        XCTAssertEqual(filtered.albums.map(\.title), ["Shared Release"], "a mixed release remains visible")
        XCTAssertEqual(filtered.albums.first?.songs.count, 3, "the album stays intact when one track is explicit")
    }

    /// A new download landing at the top of "newest first" leaves every other row's identity alone,
    /// so those rows keep their state rather than being rebuilt. A track listed twice still
    /// makes two rows.
    func testANewDownloadAtTheTopLeavesTheOtherRowsIdentitiesAlone() {
        let a = DownloadsFixtures.song("a", "A"), b = DownloadsFixtures.song("b", "B")
        let before = IndexedSong.list([a, b])
        let after = IndexedSong.list([DownloadsFixtures.song("new", "New"), a, b])
        XCTAssertEqual(after.dropFirst().map(\.id), before.map(\.id))
        XCTAssertEqual(after.map(\.index), [0, 1, 2], "each row still knows its place, for the tap that plays from it")

        let twice = IndexedSong.list([a, b, a])
        XCTAssertEqual(Set(twice.map(\.id)).count, 3)
    }

    func testHoldingSelectsOnlyInTheDownloadsFolderAndBackUndoesInOrder() {
        let song = DownloadsFixtures.song("a", "A", album: "X")
        let album = LocalLibraryListing.albums(in: [song], collections: [])[0]

        let localMusic = LocalMusicState(isDownloads: false)
        XCTAssertFalse(localMusic.hold(song, fromDrillDown: false), "elsewhere a hold opens the song menu")
        XCTAssertFalse(localMusic.hold(album))
        XCTAssertFalse(localMusic.tap(song), "a tap plays")

        let downloads = LocalMusicState(isDownloads: true)
        downloads.select(.albums)
        downloads.tap(album)
        XCTAssertEqual(downloads.drillDown?.label, "X")
        // Holding a row from the drill-down keeps the drill-down; Back first clears the selection.
        XCTAssertTrue(downloads.hold(song, fromDrillDown: true))
        XCTAssertTrue(downloads.inDrillDown)
        XCTAssertTrue(downloads.back())
        XCTAssertFalse(downloads.isSelecting)
        XCTAssertTrue(downloads.inDrillDown)
        XCTAssertTrue(downloads.back())
        XCTAssertFalse(downloads.inDrillDown)
        XCTAssertFalse(downloads.back(), "nothing left to undo: Back leaves the page")

        // Holding a song on the Songs tab puts the page back on Songs.
        downloads.select(.artists)
        XCTAssertTrue(downloads.hold(song, fromDrillDown: false))
        XCTAssertEqual(downloads.tab, .songs)
    }

    func testSelectedStorageCountsSharedLocalFilesOnceAndUpdatesWithSelection() {
        let sharedURL = URL(fileURLWithPath: "/tmp/shared.m4a")
        var first = DownloadsFixtures.song("first", "First")
        first.localPath = sharedURL.path(percentEncoded: false)
        first.localFileSizeBytes = 12
        var alias = DownloadsFixtures.song("alias", "Alias")
        alias.localUri = sharedURL.absoluteString
        alias.localFileSizeBytes = 12
        var other = DownloadsFixtures.song("other", "Other")
        other.localPath = "/tmp/other.m4a"
        other.localFileSizeBytes = 7
        let songs = [first, alias, other]
        let state = LocalMusicState(isDownloads: true)
        let selectedBytes = {
            LocalLibraryListing.totalLocalFileSizeBytes(of: songs.filter { state.isSelected($0) })
        }

        XCTAssertTrue(state.hold(first, fromDrillDown: false))
        XCTAssertEqual(selectedBytes(), 12)
        XCTAssertTrue(state.tap(alias))
        XCTAssertEqual(selectedBytes(), 12, "two selected entries sharing one local file count once")
        XCTAssertTrue(state.tap(other))
        XCTAssertEqual(selectedBytes(), 19)
        XCTAssertTrue(state.tap(first))
        XCTAssertEqual(selectedBytes(), 19, "deselecting one alias leaves the shared file selected")
        XCTAssertTrue(state.tap(alias))
        XCTAssertEqual(selectedBytes(), 7)
    }

    func testSelectedDownloadsUseDownloadOrderAndKeepSelectionForPlaylistPicker() {
        let zulu = DownloadsFixtures.song("picker-zulu", "Zulu")
        let alpha = DownloadsFixtures.song("picker-alpha", "Alpha")
        let middle = DownloadsFixtures.song("picker-middle", "Middle")
        let state = LocalMusicState(isDownloads: true)
        XCTAssertTrue(state.hold(zulu, fromDrillDown: false))
        XCTAssertTrue(state.tap(alpha))

        let downloadsOrder = LocalLibraryListing.sorted([zulu, alpha, middle], by: .titleAsc)
        XCTAssertEqual(state.selectedSongs(from: downloadsOrder).map(\.videoId), ["picker-alpha", "picker-zulu"])
        XCTAssertTrue(state.isSelecting, "building the picker input does not clear the selection")
        XCTAssertEqual(state.selectedSongs(from: downloadsOrder).map(\.videoId), ["picker-alpha", "picker-zulu"])
    }

    func testSelectedDownloadsShareLocalFilesInDisplayedOrderWithoutChangingSelection() {
        let zulu = DownloadsFixtures.song("share-zulu", "Zulu")
        let alpha = DownloadsFixtures.song("share-alpha", "Alpha")
        var remote = DownloadsFixtures.song("share-remote", "Remote")
        remote.localUri = "https://example.com/audio.m4a"
        let displayed = [zulu, remote, alpha]
        let state = LocalMusicState(isDownloads: true)
        XCTAssertTrue(state.hold(alpha, fromDrillDown: false))
        XCTAssertTrue(state.tap(zulu))
        XCTAssertTrue(state.tap(remote))

        let files = state.selectedLocalFileURLs(from: displayed)

        XCTAssertEqual(files, [URL(fileURLWithPath: "/tmp/share-zulu.m4a"), URL(fileURLWithPath: "/tmp/share-alpha.m4a")])
        XCTAssertTrue(state.isSelecting, "presenting share items must not clear the selection")
        XCTAssertEqual(state.selectedSongs(from: displayed).map(\.videoId), ["share-zulu", "share-remote", "share-alpha"])
    }

    func testAlbumSelectionIsKeptApartFromTheTracksItShares() throws {
        let shared = DownloadsFixtures.song("s", "Shared")
        let other = DownloadsFixtures.song("o", "Other")
        let groups = LocalLibraryListing.albums(in: [shared, other], collections: [
            DownloadedCollection(id: "1", title: "Album", subtitle: "", thumbnailUrl: nil, playlist: false, songs: [shared]),
            DownloadedCollection(id: "2", title: "Mix", subtitle: "", thumbnailUrl: nil, playlist: true, songs: [shared, other]),
        ])
        let album = try XCTUnwrap(groups.first { $0.key == "asked:1" })
        let playlist = try XCTUnwrap(groups.first { $0.key == "asked:2" })
        let state = LocalMusicState(isDownloads: true)

        XCTAssertTrue(state.hold(playlist))
        XCTAssertTrue(state.isSelected(playlist))
        XCTAssertFalse(state.isSelected(album), "holding a playlist doesn't appear to select an album sharing a track")
        state.tap(playlist)
        XCTAssertFalse(state.isSelecting)

        state.selectAll([shared, other])
        XCTAssertTrue(state.allSelected(of: [shared, other]))
        XCTAssertEqual(state.takeSelection(from: [other, shared]).map(\.videoId), ["o", "s"], "in list order")
    }

    /// Render smoke test: the Downloads folder hosted in a navigation stack, with its search field,
    /// tabs and every row drawn; the Albums tab and grid view draw too.
    func testTheDownloadsScreenRendersItsTabsAndRows() async throws {
        let library = makeTestDownloadLibrary(self)
        _ = try await importTones(3, into: library, test: self)
        let service = FakeDownloadsService(library: library)
        let (model, _) = makeDownloadsTestModel(self, service: service)

        let controller = await host(DownloadsScreen(), model: model, settle: 0.8)
        assertDrew(controller)
        XCTAssertTrue(controller.view.renderedIdentifiers.contains("downloads.explicitOnly"), "Downloads exposes its explicit-only filter")
        XCTAssertEqual(service.folderReads.first, .downloads, "the page read its folder when it appeared")
        let listing = LocalMusicListing(songs: service.songs(in: .downloads), collections: [], sort: model.settings.downloadedMusicSort, query: "")
        XCTAssertEqual(listing.songs.map(\.title), ["Tone 1", "Tone 2", "Tone 3"])

        model.settings.downloadedMusicViewType = .grid
        let grid = await host(DownloadsScreen(), model: model, colorScheme: .light, settle: 0.8)
        assertDrew(grid)
        let local = await host(DownloadsScreen(folder: .localMusic), model: model, settle: 0.6)
        assertDrew(local)
        XCTAssertTrue(service.folderReads.contains(.localMusic))
    }

    func testExplicitDownloadedTrackAndAlbumBadgesRenderInListAndGrid() async throws {
        var song = DownloadsFixtures.song("explicit", "Track", album: "Explicit Album")
        song.isExplicit = true
        let library = try makeTestDownloadedLibrary([song], test: self)
        let downloaded = try XCTUnwrap(library.song(for: song.videoId))
        let fileSizeBytes = try XCTUnwrap(downloaded.localFileSizeBytes)
        let fileSizeText = DownloadStorageUsage.formatted(fileSizeBytes)
        let album = try XCTUnwrap(LocalMusicListing(songs: [downloaded], collections: [], sort: .titleAsc, query: "").albums.first)
        let service = FakeDownloadsService(library: library)
        let (model, _) = makeDownloadsTestModel(self, service: service)

        let trackRow = await host(LocalSongRow(song: downloaded, fileSizeBytes: fileSizeBytes,
                                               onTap: {}, onHold: {}, onMore: {}, onSwipe: {}),
                                  model: model, inNavigation: false, inScene: true)
        XCTAssertTrue(trackRow.view.renderedLabels.contains { $0.contains("Explicit") })
        XCTAssertTrue(trackRow.view.renderedLabels.contains { $0.contains(fileSizeText) })

        let trackCard = await host(LocalSongCard(song: downloaded, fileSizeBytes: fileSizeBytes, onTap: {}, onHold: {}),
                                   model: model, inNavigation: false, inScene: true)
        XCTAssertTrue(trackCard.view.renderedLabels.contains { $0.contains(fileSizeText) })

        let albumRow = await host(LocalAlbumRow(album: album, onTap: {}, onHold: {}, onMore: {}), model: model,
                                   inNavigation: false, inScene: true)
        XCTAssertTrue(albumRow.view.renderedLabels.contains { $0.contains("Explicit") })
        XCTAssertTrue(albumRow.view.renderedIdentifiers.contains("albumRow.more"))
        let albumCard = await host(LocalAlbumCard(album: album, onTap: {}, onHold: {}, onMore: {}), model: model,
                                   inNavigation: false, inScene: true)
        XCTAssertTrue(albumCard.view.renderedLabels.contains { $0.contains("Explicit") })
        XCTAssertTrue(albumCard.view.renderedIdentifiers.contains("albumCard.more"))
    }

    func testDownloadedAlbumSizeRendersInRowsAndCardsAndCountsDistinctFiles() async throws {
        let sharedURL = URL(fileURLWithPath: "/tmp/shared-album-track.m4a")
        var first = DownloadsFixtures.song("album-first", "First", album: "Shared Album")
        first.localPath = sharedURL.path(percentEncoded: false)
        first.localFileSizeBytes = 12
        var alias = DownloadsFixtures.song("album-alias", "Alias", album: "Shared Album")
        alias.localUri = sharedURL.absoluteString
        alias.localFileSizeBytes = 12
        var other = DownloadsFixtures.song("album-other", "Other", album: "Shared Album")
        other.localPath = "/tmp/other-album-track.m4a"
        other.localFileSizeBytes = 7
        let album = try XCTUnwrap(LocalLibraryListing.albums(in: [first, alias, other], collections: []).first)
        let bytes = LocalLibraryListing.totalLocalFileSizeBytes(of: album.songs)
        let formatted = DownloadStorageUsage.formatted(bytes)
        XCTAssertEqual(bytes, 19, "a shared local file contributes only once")

        let service = FakeDownloadsService(library: makeTestDownloadLibrary(self))
        let (model, _) = makeDownloadsTestModel(self, service: service)
        let row = await host(LocalAlbumRow(album: album, fileSizeBytes: bytes, onTap: {}, onHold: {}),
                             model: model, inNavigation: false, inScene: true)
        XCTAssertTrue(row.view.renderedLabels.contains { $0.contains(formatted) })

        let card = await host(LocalAlbumCard(album: album, fileSizeBytes: bytes, onTap: {}, onHold: {}),
                              model: model, inNavigation: false, inScene: true)
        XCTAssertTrue(card.view.renderedLabels.contains { $0.contains(formatted) })
    }

    /// The shell's `.localMusic` route reaches the Local Music folder, not Downloads:
    /// the destination — not just the browse-id mapping — reads `local:all`'s folder.
    func testTheLocalMusicRouteReadsTheLocalMusicFolder() async throws {
        let library = makeTestDownloadLibrary(self)
        // One track, so the folder isn't empty: an empty Local Music page opens the Files picker,
        // which this test isn't about and shouldn't present.
        _ = try await importTones(1, into: library, test: self)
        let service = FakeDownloadsService(library: library)
        let (model, _) = makeDownloadsTestModel(self, service: service)

        let controller = await host(RouteDestination(route: .localMusic), model: model, settle: 0.6)
        assertDrew(controller)
        XCTAssertTrue(service.folderReads.contains(.localMusic), "the Local music route read the Local Music folder")
        XCTAssertFalse(service.folderReads.contains(.downloads), "and never the Downloads folder")
    }

    func testAnEmptyDownloadsFolderSaysSo() async {
        let service = FakeDownloadsService(library: makeTestDownloadLibrary(self))
        let (model, _) = makeDownloadsTestModel(self, service: service)
        let controller = await host(DownloadsScreen(), model: model, settle: 0.6)
        assertDrew(controller)
        XCTAssertTrue(service.songs(in: .downloads).isEmpty)
        XCTAssertEqual(LocalFolder.downloads.emptyMessage, DownloadsText.noDownloadedTracks)
        XCTAssertNotEqual(DownloadsText.noDownloadedTracks, "no_downloaded_tracks", "the string table is bundled")
    }

    func testFilesImportFeedsTheSameLibrary() async throws {
        let library = makeTestDownloadLibrary(self)
        let service = FakeDownloadsService(library: library)
        let directory = makeTemporaryDirectory(self)
        let file = try TestAudio.tone(seconds: 2, format: .m4a, in: directory, name: "Picked in Files")
        let result = await service.importFiles(at: [file])
        XCTAssertEqual(result.imported.count, 1)
        XCTAssertEqual(service.songs(in: .localMusic).map(\.title), ["Picked in Files"])
        XCTAssertTrue(LocalMusicImporter.isImportedID(result.imported[0].videoId))
    }
}
