import BitChordCore
@testable import Downloads
import InnerTube
import PlaybackQueue
import Observation
import SwiftUI
import XCTest
@testable import BitChord

// The Collections view models (CollectionsStore) against a fake YouTube Music, one class per
// PORTING.md feature.

@MainActor
final class AlbumPlaylistPageTests: XCTestCase {
    /// PORTING.md "Album and playlist pages" done criterion: the user opens an album, taps Shuffle,
    /// and the queue is that album, shuffled.
    func testOpeningAnAlbumAndTappingShuffleQueuesThatAlbumShuffled() async throws {
        await enableAccessibilityTree()
        let service = FakeCollectionsService()
        service.songPages[CollectionsFixtures.albumId] = CollectionsFixtures.albumPage
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        let harness = PlayerHarness(test: self)
        let host = await host(AlbumPlaylistScreen(browseId: CollectionsFixtures.albumId, seed: nil), model: model,
                              player: harness.player, inScene: true, settle: 0.8)

        let found = await host.view.control(identifier: "detail.shuffle", label: L10n.shuffle)
        let shuffle = try XCTUnwrap(found, "the Shuffle button is not on screen: \(host.view.renderedLabels)")
        XCTAssertTrue(shuffle.accessibilityActivate(), "the button took no tap")

        let songs = CollectionsFixtures.albumSongs
        XCTAssertTrue(harness.player.shuffleEnabled)
        XCTAssertEqual(Set(harness.player.songs.map(\.videoId)), Set(songs.map(\.videoId)))
        XCTAssertEqual(harness.player.songs.count, songs.count)
        XCTAssertEqual(harness.player.playingFromSource?.id, CollectionsFixtures.albumId)
    }

    /// The page is drawn from what the card knew, then filled in from the header: an album's
    /// header title and subtitle (with its year) replace the ones it was opened with (a song's menu
    /// may know only the song's title), the description is kept for About.
    func testAnOpenedAlbumTakesItsHeaderAndDescription() async {
        let (store, service) = makeCollectionsStore()
        service.songPages[CollectionsFixtures.albumId] = CollectionsFixtures.albumPage
        let seed = BrowseItem(browseId: CollectionsFixtures.albumId, title: "One More Time", subtitle: "Daft Punk", thumbnailUrl: nil, type: .album)
        await store.openPage(CollectionsFixtures.albumId, seed: seed, type: .album)
        let page = store.page(CollectionsFixtures.albumId)
        XCTAssertEqual(page?.title, "Discovery")
        XCTAssertEqual(page?.subtitle, "Album • Daft Punk • 2001")
        XCTAssertEqual(page?.type, .album)
        XCTAssertNotNil(page?.description)
        XCTAssertEqual(page?.library?.saved, false)
    }

    /// A long playlist carries on behind the reader: continuations are appended, suggestions kept
    /// apart, and a page that repeats itself ends the walk.
    func testALongPlaylistIsFilledInFromItsContinuations() async {
        let (store, service) = makeCollectionsStore()
        service.songPages["VLPLlong"] = .init(songs: [CollectionsFixtures.song("a", "A")], continuation: "t1")
        service.continuations["t1"] = .init(songs: [CollectionsFixtures.song("b", "B")], continuation: "t2",
                                            suggested: [CollectionsFixtures.song("s", "Suggested")])
        service.continuations["t2"] = .init(songs: [CollectionsFixtures.song("b", "B")], continuation: "t3")
        await store.openPage("VLPLlong", seed: nil, type: .playlist)
        XCTAssertEqual(store.page("VLPLlong")?.songs.value?.map(\.videoId), ["a", "b"])
        XCTAssertEqual(store.page("VLPLlong")?.suggestedSongs.map(\.videoId), ["s"])
        XCTAssertFalse(service.calls.contains("more:t3"))
    }

    /// Saving to the library is optimistic and rolled back when YouTube refuses.
    func testSavingToTheLibraryIsOptimisticAndRolledBackOnRefusal() async {
        let (store, service) = makeCollectionsStore()
        service.songPages[CollectionsFixtures.albumId] = CollectionsFixtures.albumPage
        await store.openPage(CollectionsFixtures.albumId, seed: nil, type: .album)

        await store.toggleLibrary(CollectionsFixtures.albumId)
        XCTAssertEqual(store.page(CollectionsFixtures.albumId)?.library?.saved, true)
        XCTAssertTrue(service.calls.contains("saved:OLAK5uy_album:true"))
        XCTAssertTrue(store.libraryStale)

        service.failWrites = true
        await store.toggleLibrary(CollectionsFixtures.albumId)
        XCTAssertEqual(store.page(CollectionsFixtures.albumId)?.library?.saved, true, "a refused write is rolled back")
    }

    /// An empty page says so rather than drawing nothing; a failed one shows its error.
    func testAnEmptyOrFailedPageSaysSo() async {
        let (store, service) = makeCollectionsStore()
        service.songPages["VLPLempty"] = .init(songs: [], continuation: nil)
        await store.openPage("VLPLempty", seed: nil, type: .playlist)
        XCTAssertEqual(store.page("VLPLempty")?.songs.errorMessage, L10n.noTracksHere)
        await store.openPage("VLPLmissing", seed: nil, type: .playlist)
        XCTAssertNotNil(store.page("VLPLmissing")?.songs.errorMessage)
    }

    /// Hosted and laid out: the page asks for its tracks as it appears and draws them.
    func testTheAlbumPageRenders() async {
        let service = FakeCollectionsService()
        service.songPages[CollectionsFixtures.albumId] = CollectionsFixtures.albumPage
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        let host = await host(AlbumPlaylistScreen(browseId: CollectionsFixtures.albumId, seed: nil), model: model)
        XCTAssertTrue(service.calls.contains("browse:\(CollectionsFixtures.albumId)"))
        XCTAssertEqual(store.page(CollectionsFixtures.albumId)?.songs.value?.count, 4)
        XCTAssertGreaterThan(host.view.bounds.height, 0)
        let light = await self.host(AlbumPlaylistScreen(browseId: CollectionsFixtures.albumId, seed: nil), model: model, colorScheme: .light)
        XCTAssertGreaterThan(light.view.bounds.height, 0)
    }

    func testDownloadedOnlyFilterIsAvailableOnAlbumsAndPlaylists() async throws {
        await enableAccessibilityTree()
        for browseId in ["MPREb_filter_\(UUID().uuidString)", "VLPLfilter_\(UUID().uuidString)"] {
            let service = FakeCollectionsService()
            let songs = [
                CollectionsFixtures.song("filter-a-\(UUID().uuidString)", "Filter Alpha"),
                CollectionsFixtures.song("filter-b-\(UUID().uuidString)", "Filter Beta"),
            ]
            service.songPages[browseId] = .init(
                songs: songs,
                continuation: nil,
                library: nil,
                header: InnerTubeParser.BrowseHeader(title: "Filtered Release", subtitle: "Artist", thumbnailUrl: nil),
                description: nil
            )
            let (model, _, _) = makeCollectionsTestModel(self, service: service)
            let page = await host(AlbumPlaylistScreen(browseId: browseId, seed: nil), model: model,
                                  inScene: true, settle: 0.8)
            let filterFound = await page.view.control(identifier: "detail.downloadedFilter", label: "All Tracks")
            let filterControl = try XCTUnwrap(filterFound, "the downloaded filter is missing: \(page.view.renderedLabels)")
            XCTAssertTrue(filterControl.accessibilityActivate())
            await waitUntil("the downloaded-only state hides unsaved rows") {
                page.view.renderedLabels.contains("Downloaded Only")
                    && !page.view.renderedLabels.contains("Filter Alpha")
                    && !page.view.renderedLabels.contains("Filter Beta")
            }
            XCTAssertTrue(page.view.renderedLabels.contains(L10n.nothingMatches("")), "the normal empty state appears")

            let allTracksFound = await page.view.control(identifier: "detail.downloadedFilter", label: "Downloaded Only")
            let allTracksControl = try XCTUnwrap(allTracksFound, "the all-tracks option is missing: \(page.view.renderedLabels)")
            XCTAssertTrue(allTracksControl.accessibilityActivate())
            await waitUntil("all release tracks return when the filter is cleared") {
                page.view.renderedLabels.contains("Filter Alpha") && page.view.renderedLabels.contains("Filter Beta")
            }
        }
    }

    /// DetailScreen.kt's header canvas: an album asks for its looping clip by title and credit once
    /// the header has said whose it is; a playlist never does, nor does anything with the setting off.
    func testAnAlbumHeaderLooksUpItsCanvasAndAPlaylistDoesNot() async {
        let service = FakeCollectionsService()
        service.songPages[CollectionsFixtures.albumId] = CollectionsFixtures.albumPage
        service.songPages[CollectionsFixtures.playlistId] = YTMusicRepository.SongPage(
            songs: CollectionsFixtures.playlistSongs, continuation: nil, library: nil,
            header: InnerTubeParser.BrowseHeader(title: "Mine", subtitle: "Playlist • Me", thumbnailUrl: nil), description: nil)
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        model.settings.animatedCanvas = true

        _ = await host(AlbumPlaylistScreen(browseId: CollectionsFixtures.albumId, seed: nil), model: model)
        XCTAssertEqual(service.albumCanvasRequests.last, "Discovery|Daft Punk")
        XCTAssertFalse(service.albumCanvasRequests.contains { $0.hasPrefix("|") || $0.hasSuffix("|") },
                       "never asked before the title and credit are known")

        service.albumCanvasRequests = []
        _ = await host(AlbumPlaylistScreen(browseId: CollectionsFixtures.playlistId, seed: nil), model: model)
        XCTAssertEqual(service.albumCanvasRequests, [])

        // The same album, whose title and credit are known: only the setting keeps it from asking.
        model.settings.animatedCanvas = false
        _ = await host(AlbumPlaylistScreen(browseId: CollectionsFixtures.albumId, seed: nil), model: model)
        XCTAssertEqual(service.albumCanvasRequests, [])
    }
}

@MainActor
final class ArtistPageTests: XCTestCase {
    /// PORTING.md "Artist pages" done criterion: the user sees top songs, and subscribing survives
    /// a refresh.
    func testSubscribingToAnArtistSurvivesARefresh() async {
        let (store, service) = makeCollectionsStore()
        service.artistPages[CollectionsFixtures.artistId] = CollectionsFixtures.artistPage
        await store.openPage(CollectionsFixtures.artistId, seed: nil, type: .artist)
        XCTAssertEqual(store.page(CollectionsFixtures.artistId)?.songs.value?.count, 25)
        XCTAssertEqual(store.page(CollectionsFixtures.artistId)?.title, "Daft Punk")
        XCTAssertEqual(store.page(CollectionsFixtures.artistId)?.subscription?.subscribed, false)

        await store.toggleSubscription(CollectionsFixtures.artistId)
        XCTAssertEqual(store.page(CollectionsFixtures.artistId)?.subscription?.subscribed, true)

        // Refresh: the page is read again from YouTube.
        await store.openPage(CollectionsFixtures.artistId, seed: nil, type: .artist)
        XCTAssertEqual(store.page(CollectionsFixtures.artistId)?.subscription?.subscribed, true)
        XCTAssertTrue(service.calls.contains("subscribed:UCartist:true"))
    }

    /// Top songs stop at twenty, four to a column; a release shelf shows five cards and "Show all".
    func testTopSongsAndReleaseShelvesAreCapped() {
        let page = CollectionsFixtures.artistPage
        XCTAssertEqual(page.songs.count, 25)
        let columns = CollectionsLimits.columns(of: CollectionsLimits.topSongs(of: page.songs))
        XCTAssertEqual(columns.map(\.count), [4, 4, 4, 4, 4])
        XCTAssertEqual(columns.first?.first?.videoId, "a1")
        XCTAssertEqual(columns.last?.last?.videoId, "a20")

        let releases = page.sections[0].items
        XCTAssertEqual(releases.count, 7)
        let capped = CollectionsLimits.releaseRow(releases)
        XCTAssertEqual(capped.shown.map(\.title), (1...5).map { "Album \($0)" })
        XCTAssertTrue(capped.canShowAll)
        let short = CollectionsLimits.releaseRow(Array(releases.prefix(5)))
        XCTAssertEqual(short.shown.count, 5)
        XCTAssertFalse(short.canShowAll, "a shelf of exactly five has nothing more to show")
    }

    /// A card on an artist page opens as an album unless its id says otherwise (MainActivity's
    /// `onSectionItemClick` → `openDetail` → `browseTypeOf`): a related artist opens an artist page,
    /// a "Featured on" playlist a playlist.
    func testACardOnAnArtistPageOpensAsWhatItsIdSays() {
        func route(_ id: String) -> AppRoute? {
            ArtistScreen.route(for: ShelfItem(title: "x", subtitle: "", thumbnailUrl: nil, videoId: nil, browseId: id))
        }
        guard case .album(let album, _)? = route("MPREb_1") else { return XCTFail("album card") }
        XCTAssertEqual(album, "MPREb_1")
        guard case .artist(let artist, _)? = route("UCother") else { return XCTFail("artist card") }
        XCTAssertEqual(artist, "UCother")
        guard case .playlist(let playlist, _)? = route("VLPLfeatured") else { return XCTFail("playlist card") }
        XCTAssertEqual(playlist, "VLPLfeatured")
        XCTAssertNil(route(""))
    }

    func testAFailedSubscribeIsRolledBack() async {
        let (store, service) = makeCollectionsStore()
        service.artistPages[CollectionsFixtures.artistId] = CollectionsFixtures.artistPage
        await store.openPage(CollectionsFixtures.artistId, seed: nil, type: .artist)
        service.failWrites = true
        await store.toggleSubscription(CollectionsFixtures.artistId)
        XCTAssertEqual(store.page(CollectionsFixtures.artistId)?.subscription?.subscribed, false)
    }

    func testTheArtistPageRenders() async {
        let service = FakeCollectionsService()
        service.artistPages[CollectionsFixtures.artistId] = CollectionsFixtures.artistPage
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        let host = await host(ArtistScreen(browseId: CollectionsFixtures.artistId, seed: nil), model: model)
        XCTAssertTrue(service.calls.contains("artist:\(CollectionsFixtures.artistId)"))
        XCTAssertEqual(store.page(CollectionsFixtures.artistId)?.sections.count, 1)
        XCTAssertGreaterThan(host.view.bounds.height, 0)
    }
}

@MainActor
final class LibraryTests: XCTestCase {
    private func libraryPage() -> LibraryPage {
        LibraryPage(
            likedSongs: [CollectionsFixtures.song("liked1", "Liked")],
            librarySongs: [],
            shelves: [
                HomeShelf(title: "Playlists", items: [CollectionsFixtures.card("VLLM", "Liked Music"), CollectionsFixtures.card("VLPLmine", "Mine")]),
                HomeShelf(title: "Albums", items: [CollectionsFixtures.card("MPREb_1", "Discovery")]),
                HomeShelf(title: "Subscriptions", items: [CollectionsFixtures.card("UCartist", "Daft Punk")]),
            ],
            likedContinuation: "liked-more"
        )
    }

    /// "Download all" on a playlist kept on this device draws no second card; once the playlist is
    /// deleted, the downloaded copy shows like any playlist downloaded whole.
    func testADownloadedDevicePlaylistHasOneCardUntilThePlaylistIsDeleted() throws {
        let (store, _) = makeCollectionsStore()
        let kept = DevicePlaylist(id: "sp_local_1", title: "Drive", songs: [CollectionsFixtures.song("a", "A")])
        var filed: DownloadTarget?
        store.enqueueDownloads = { filed = $1 }
        store.downloadAll(kept.songs, item: kept.browseItem)
        let target = try XCTUnwrap(filed)
        let copy = SavedCollection(id: target.id, title: target.title, subtitle: target.subtitle, playlist: target.playlist,
                                   videoIds: ["a"])
        func cards(_ devicePlaylists: [DevicePlaylist]) -> [String] {
            LibraryShelves.onDevice(settings: makeTestSettings(), downloadedPlaylists: [copy], devicePlaylists: devicePlaylists)
                .items.filter { $0.title == "Drive" }.compactMap(\.browseId)
        }

        XCTAssertEqual(cards([kept]), [kept.browseId])
        let orphan = cards([])
        XCTAssertEqual(orphan, [DownloadLibrary.pageId(for: copy.id)])
        XCTAssertEqual(orphan.first.flatMap(DownloadLibrary.recordId(of:)), copy.id, "it opens the downloaded songs")
    }

    /// PORTING.md "Library": the signed-in library's shelves, Liked Music among the playlists, and
    /// the rest of Liked Music synced into the ratings behind it.
    func testASignedInListenerSeesTheirShelvesWithLikedMusicAsAPlaylist() async throws {
        let (store, service) = makeCollectionsStore()
        service.libraryPage = libraryPage()
        await store.loadLibraryIfNeeded()
        let page = try XCTUnwrap(store.library.value)
        XCTAssertEqual(page.shelves.map(\.title), ["Playlists", "Albums", "Subscriptions"])
        // YouTube lists Liked Music among the playlist cards; the Library opens it as a playlist.
        let liked = try XCTUnwrap(page.shelves[0].items.first { $0.title == "Liked Music" })
        XCTAssertEqual(liked.shelfBrowseItem?.type, .playlist)
        XCTAssertNil(page.likedContinuation, "the continuation is consumed, never kept as page state")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(service.calls.contains("syncLiked:liked-more"))

        // Shown again with nothing changed: no second fetch.
        await store.loadLibraryIfNeeded()
        XCTAssertEqual(service.calls.filter { $0 == "library" }.count, 1)
    }

    /// Signed out, nothing is fetched: the page shows the sign-in prompt instead.
    func testSignedOutTheLibraryIsNotFetched() async {
        let service = FakeCollectionsService()
        service.isSignedIn = false
        let (store, _) = makeCollectionsStore(service)
        await store.loadLibraryIfNeeded()
        XCTAssertTrue(store.library.isLoading)
        XCTAssertFalse(service.calls.contains("library"))
    }

    /// A write marks the library stale; the next visit fetches it again. A different listener's
    /// library is never shown to the next.
    func testAStaleOrSomeoneElsesLibraryIsFetchedAgain() async {
        let (store, service) = makeCollectionsStore()
        service.libraryPage = libraryPage()
        await store.loadLibraryIfNeeded()
        store.libraryStale = true
        await store.libraryShown()
        XCTAssertEqual(service.calls.filter { $0 == "library" }.count, 2)
        XCTAssertFalse(store.libraryStale)

        service.listenerKey = "listener-2"
        await store.loadLibraryIfNeeded()
        XCTAssertEqual(service.calls.filter { $0 == "library" }.count, 3)
    }

    /// A → B → A paints A's page from the snapshot while A's second fetch is still
    /// open, and the snapshot is never seeded from B — the identity guard stays the owner of
    /// whose data is whose.
    func testSwitchingBackPaintsFromTheSnapshotWhileTheRefreshRuns() async throws {
        let (store, service) = makeCollectionsStore()
        service.libraryPage = libraryPage()
        await store.loadLibraryIfNeeded()
        XCTAssertEqual(service.calls.filter { $0 == "library" }.count, 1)

        // A → B: A's page is snapshotted on the way out; B fetches its own.
        service.listenerKey = "listener-2"
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "B's shelf", items: [CollectionsFixtures.card("Bcard", "B only")]),
        ])
        await store.loadLibraryIfNeeded()
        XCTAssertEqual(service.calls.filter { $0 == "library" }.count, 2)
        XCTAssertEqual(store.library.value?.shelves.map(\.title), ["B's shelf"])

        // B → A with A's second fetch held open: the snapshot paints before it returns.
        service.listenerKey = "listener-1"
        service.libraryPage = libraryPage()
        service.holdLibrary = true
        let entered = expectation(description: "A's refresh fetch entered")
        service.libraryEntered = entered
        let switchBack = Task { await store.loadLibraryIfNeeded() }
        await fulfillment(of: [entered], timeout: 5)
        // A failed assertion still lets the held fetch finish, so the fake is never left suspended.
        defer { service.releaseLibrary() }

        let painted = try XCTUnwrap(store.library.value, "A's page is up from the snapshot")
        XCTAssertEqual(painted.shelves.map(\.title), ["Playlists", "Albums", "Subscriptions"],
                       "A's snapshot holds A's data, never B's")
        XCTAssertEqual(service.calls.filter { $0 == "library" }.count, 3)

        // Distinct refresh data: the assertions below only pass if the fetch behind the snapshot
        // is applied, not dropped (e.g. by a regressed listener-identity guard).
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Refreshed Albums", items: [CollectionsFixtures.card("MPREb_2", "Homework")]),
        ])
        service.releaseLibrary()
        await switchBack.value
        XCTAssertEqual(service.calls.filter { $0 == "library" }.count, 3, "one refresh behind the snapshot, no extra fetch")
        XCTAssertEqual(store.library.value?.shelves.map(\.title), ["Refreshed Albums"],
                       "the refresh that ran behind the snapshot was applied")
    }

    /// Back to A while B's first fetch is still out. The page on screen is B's spinner,
    /// not A's, so A's snapshot paints at once instead of a second spinner.
    func testSwitchingBackWhileTheOtherListenersFetchIsOutStillPaintsTheSnapshot() async throws {
        let (store, service) = makeCollectionsStore()
        service.libraryPage = libraryPage()
        await store.loadLibraryIfNeeded()                       // A

        // A → B, with B's first fetch held open.
        service.listenerKey = "listener-2"
        service.holdLibrary = true
        let bEntered = expectation(description: "B's fetch entered")
        service.libraryEntered = bEntered
        let toB = Task { await store.loadLibraryIfNeeded() }
        await fulfillment(of: [bEntered], timeout: 5)
        defer { service.releaseLibrary() }
        XCTAssertTrue(store.library.isLoading, "B's page is loading")

        // Back to A before B answers.
        service.listenerKey = "listener-1"
        let aEntered = expectation(description: "A's refresh fetch entered")
        service.libraryEntered = aEntered
        let backToA = Task { await store.loadLibraryIfNeeded() }
        await fulfillment(of: [aEntered], timeout: 5)

        let painted = try XCTUnwrap(store.library.value, "A's page is up from the snapshot, not a spinner")
        XCTAssertEqual(painted.shelves.map(\.title), ["Playlists", "Albums", "Subscriptions"])

        service.releaseLibrary()
        await toB.value
        await backToA.value
        XCTAssertEqual(store.library.value?.shelves.map(\.title), ["Playlists", "Albums", "Subscriptions"])
        XCTAssertEqual(service.calls.filter { $0 == "library" }.count, 3, "A, B, and A's refresh")
    }

    /// Signing out drops the snapshots. The listener who signs back in fetches fresh
    /// instead of painting what was on screen before the sign-out.
    func testSigningOutClearsTheSnapshots() async throws {
        let (store, service) = makeCollectionsStore()
        service.libraryPage = libraryPage()
        await store.loadLibraryIfNeeded()                       // A
        service.listenerKey = "listener-2"
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "B's shelf", items: [CollectionsFixtures.card("Bcard", "B only")]),
        ])
        await store.loadLibraryIfNeeded()                       // B
        service.listenerKey = "listener-1"
        service.libraryPage = libraryPage()
        await store.loadLibraryIfNeeded()                       // back to A: painted from the snapshot
        XCTAssertEqual(service.calls.filter { $0 == "library" }.count, 3)
        XCTAssertEqual(store.library.value?.shelves.map(\.title), ["Playlists", "Albums", "Subscriptions"])

        // Sign out: the Library screen's task runs against the nil listener.
        service.isSignedIn = false
        service.listenerKey = nil
        await store.loadLibraryIfNeeded()

        // Sign back in as the same listener: no snapshot is left, so the page loads from the fetch.
        service.isSignedIn = true
        service.listenerKey = "listener-1"
        service.holdLibrary = true
        let entered = expectation(description: "the post-sign-out fetch entered")
        service.libraryEntered = entered
        let reload = Task { await store.loadLibraryIfNeeded() }
        await fulfillment(of: [entered], timeout: 5)
        XCTAssertTrue(store.library.isLoading, "the snapshot died with the sign-out")
        service.releaseLibrary()
        await reload.value
        XCTAssertEqual(service.calls.filter { $0 == "library" }.count, 4)
        XCTAssertEqual(store.library.value?.shelves.map(\.title), ["Playlists", "Albums", "Subscriptions"])
    }

    func testAnEmptyLibrarySaysSo() async {
        let (store, _) = makeCollectionsStore()
        await store.loadLibrary()
        XCTAssertEqual(store.library.errorMessage, L10n.libraryEmpty)
    }

    func testTheLibraryRendersSignedInAndSignedOut() async {
        let service = FakeCollectionsService()
        service.libraryPage = libraryPage()
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        let host = await host(LibraryScreen(), model: model)
        XCTAssertNotNil(store.library.value)
        XCTAssertGreaterThan(host.view.bounds.height, 0)

        let signedOut = FakeCollectionsService()
        signedOut.isSignedIn = false
        let (outModel, outStore, _) = makeCollectionsTestModel(self, service: signedOut)
        _ = await self.host(LibraryScreen(), model: outModel, colorScheme: .light)
        XCTAssertTrue(outStore.library.isLoading)
        XCTAssertFalse(signedOut.calls.contains("library"))
    }

    /// Spotify import remains available while signed out, and the New Playlist control offers sign-in.
    func testSignedOutTheLibraryOffersImportSpotifyAndNewPlaylist() async {
        await enableAccessibilityTree()
        let signedOut = FakeCollectionsService()
        signedOut.isSignedIn = false
        let (model, _, _) = makeCollectionsTestModel(self, service: signedOut)
        let host = await host(LibraryScreen(), model: model, inScene: true, settle: 0.8)
        await waitUntil("the Library's shelves are on screen") { host.view.renderedLabels.contains { $0.contains(L10n.importSpotify) } }
        let labels = host.view.renderedLabels
        XCTAssertTrue(labels.contains { $0.contains(L10n.importSpotify) }, "\(labels)")
        XCTAssertTrue(labels.contains { $0.contains(L10n.librarySignInDescription) }, "\(labels)")
        XCTAssertTrue(labels.contains { $0.contains(L10n.newPlaylist) }, "\(labels)")
        XCTAssertFalse(signedOut.calls.contains("library"))
    }

    /// Signed-out device playlists are visible in the Playlists category, without a five-item cap.
    func testSignedOutThePlaylistsCategoryShowsAllDevicePlaylists() async throws {
        await enableAccessibilityTree()
        let signedOut = FakeCollectionsService()
        signedOut.isSignedIn = false
        let (model, store, _) = makeCollectionsTestModel(self, service: signedOut)
        for number in 1...5 {
            _ = store.saveDevicePlaylist(title: "Import \(number)", songs: [CollectionsFixtures.song("d\(number)", "Song")])
        }
        let host = await host(LibraryCategoryScreen(category: .playlists), model: model, inScene: true, settle: 0.8)
        await waitUntil("the saved playlists appear in their category") {
            host.view.renderedLabels.contains { $0.contains("Import 5") }
        }
        let labels = host.view.renderedLabels
        for number in 1...5 {
            XCTAssertTrue(labels.contains { $0.contains("Import \(number)") }, "missing playlist: \(labels)")
        }
        XCTAssertEqual(store.devicePlaylists.playlists.count, 5, "the category list is not capped")
    }

    /// The retained Show all destination still reads the shelf live, pins first, and keeps its New playlist tile.
    func testShowAllRendersTheWholeShelf() async {
        await enableAccessibilityTree()
        let service = FakeCollectionsService()
        service.libraryPage = libraryPage()
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        await store.loadLibrary()
        // "Mine" sits behind "Liked Music" on the shelf; pinned, it leads.
        XCTAssertTrue(model.settings.togglePinnedPlaylist("VLPLmine"))
        let host = await host(LibraryShowAllScreen(browseId: LibraryShelves.keyPrefix + "Playlists", title: "Playlists"), model: model,
                              inScene: true, settle: 0.8)
        await waitUntil("the shelf's cards are on screen") { host.view.renderedLabels.contains { $0.contains("Mine") } }
        let labels = host.view.renderedLabels
        let create = labels.firstIndex { $0.contains(L10n.newPlaylist) }
        let mine = labels.firstIndex { $0.contains("Mine") }
        let liked = labels.firstIndex { $0.contains("Liked Music") }
        XCTAssertNotNil(create, "the New playlist tile is kept: \(labels)")
        XCTAssertNotNil(mine, "\(labels)")
        XCTAssertNotNil(liked, "\(labels)")
        if let create, let mine, let liked {
            XCTAssertLessThan(create, mine, "the New playlist tile leads the grid")
            XCTAssertLessThan(mine, liked, "the pinned playlist comes first")
        }
    }

    /// The Library now leads with configurable categories; full collections appear on their detail pages.
    func testTheLibraryShowsCategoriesAndCategoryDetailsShowTheirItems() async throws {
        await enableAccessibilityTree()
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(
            likedSongs: [],
            librarySongs: [],
            shelves: [
                HomeShelf(title: "Playlists", items: [
                    CollectionsFixtures.card("VLLM", "Liked Music"),
                    CollectionsFixtures.card("VLPLmine", "Mine"),
                ]),
                HomeShelf(title: "Albums", items: (1...6).map { CollectionsFixtures.card("MPREb_\($0)", "Album \($0)") }),
            ]
        )
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        await store.loadLibrary()
        XCTAssertTrue(model.settings.togglePinnedPlaylist("VLPLmine"))

        let root = await host(LibraryScreen(), model: model, inScene: true, settle: 0.8)
        let rootLabels = root.view.renderedLabels
        XCTAssertTrue(rootLabels.contains { $0.contains(L10n.playlists) }, "\(rootLabels)")
        XCTAssertTrue(rootLabels.contains { $0.contains(L10n.albums) }, "\(rootLabels)")
        XCTAssertTrue(rootLabels.contains { $0.contains(L10n.newPlaylist) }, "\(rootLabels)")
        XCTAssertTrue(rootLabels.contains { $0.contains(L10n.importSpotify) }, "\(rootLabels)")
        XCTAssertFalse(rootLabels.contains { $0.contains("Album 1") }, "collection entries belong on their category page")

        let playlists = await host(LibraryCategoryScreen(category: .playlists), model: model, inScene: true, settle: 0.8)
        await waitUntil("the playlist category rows are visible") {
            playlists.view.renderedLabels.contains { $0.contains("Mine") }
        }
        let playlistLabels = playlists.view.renderedLabels
        let mine = try XCTUnwrap(playlistLabels.firstIndex { $0.contains("Mine") }, "\(playlistLabels)")
        let liked = try XCTUnwrap(playlistLabels.firstIndex { $0.contains("Liked Music") }, "\(playlistLabels)")
        XCTAssertLessThan(mine, liked, "pinned playlists lead their category")

        let albums = await host(LibraryCategoryScreen(category: .albums), model: model, inScene: true, settle: 0.8)
        await waitUntil("the album category rows are visible") {
            albums.view.renderedLabels.contains { $0.contains("Album 6") }
        }
        XCTAssertTrue(albums.view.renderedLabels.contains { $0.contains("Album 6") }, "the category list is not capped")
    }

    func testSelectAllLibraryAlbumsSelectsVisibleRowsAndDisablesWhenComplete() async throws {
        await enableAccessibilityTree()
        let firstAlbum = CollectionsFixtures.card("MPREb_select_all_first", "Select All First")
        let secondAlbum = CollectionsFixtures.card("MPREb_select_all_second", "Select All Second")
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Albums", items: [firstAlbum, secondAlbum]),
        ])
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        let page = await host(LibraryCategoryScreen(category: .albums), model: model, inScene: true, settle: 0.8)
        await waitUntil("the album rows are visible") { page.view.renderedLabels.contains(secondAlbum.title) }

        let begin = await page.view.control(identifier: "library.category.selectAlbums", label: "Select Albums")
        XCTAssertTrue(try XCTUnwrap(begin, "album selection is missing: \(page.view.renderedLabels)").accessibilityActivate())
        let firstRow = try XCTUnwrap(page.view.element(labelContaining: firstAlbum.title))
        XCTAssertTrue(firstRow.accessibilityActivate())
        await waitUntil("one visible album is selected") { page.view.renderedLabels.contains("1 \(L10n.selected)") }

        let selectAll = await page.view.control(identifier: "library.category.albumSelectAll", label: L10n.selectAll)
        XCTAssertTrue(try XCTUnwrap(selectAll, "Select All is missing: \(page.view.renderedLabels)").accessibilityActivate())
        await waitUntil("Select All adds the other visible album") {
            page.view.renderedLabels.contains("2 \(L10n.selected)")
        }
        let allSelected = await page.view.control(identifier: "library.category.albumSelectAll", label: L10n.selectAll)
        XCTAssertFalse(try XCTUnwrap(allSelected).accessibilityActivate(), "Select All is disabled once every visible album is selected")
    }

    func testLibraryAlbumDownloadedTrackCountTracksLocalDownloadChanges() async throws {
        await enableAccessibilityTree()
        let albumID = "MPREb_download_count"
        let nextAlbumID = "MPREb_download_count_next"
        let album = CollectionsFixtures.card(albumID, "Counted Album")
        let nextAlbum = CollectionsFixtures.card(nextAlbumID, "Next Album")
        let downloadedTrack = CollectionsFixtures.song("counted-download", "Downloaded Track")
        let importedTrack = CollectionsFixtures.song("counted-import", "Imported Track")
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Albums", items: [album, nextAlbum]),
        ])
        service.allSongsById[albumID] = [downloadedTrack, importedTrack]
        service.allSongsById[nextAlbumID] = [CollectionsFixtures.song("other-album-track", "Other Album Track")]
        let library = try makeTestDownloadedLibrary([], test: self)
        let importedPath = "Imported/count-test.m4a"
        try Data("imported audio".utf8).write(to: library.store.url(forRelativePath: importedPath))
        library.rememberImported(SavedTrackRecord(
            videoId: importedTrack.videoId, title: importedTrack.title, artist: importedTrack.artist,
            path: importedPath, origin: .imported
        ))
        let (model, _, _) = makeCollectionsTestModel(self, service: service, downloadLibrary: library)
        let page = await host(LibraryCategoryScreen(category: .albums), model: model, inScene: true, settle: 0.8)

        func albumRow(_ item: ShelfItem) -> NSObject? {
            page.view.element(labelContaining: item.title)
        }
        await waitUntil("album track lists resolve and imported audio is excluded") {
            albumRow(album)?.accessibilityLabel?.contains(L10n.trackCountPlural(0)) == true
                && albumRow(nextAlbum)?.accessibilityLabel?.contains(L10n.trackCountPlural(0)) == true
        }
        let initialFirstIndex = try XCTUnwrap(page.view.renderedLabels.firstIndex { $0.contains(album.title) })
        let initialNextIndex = try XCTUnwrap(page.view.renderedLabels.firstIndex { $0.contains(nextAlbum.title) })
        XCTAssertLessThan(initialFirstIndex, initialNextIndex, "download counts do not reorder Library albums")

        let downloadedPath = "Tracks/count-test.m4a"
        let downloadedFile = library.store.url(forRelativePath: downloadedPath)
        try Data("downloaded audio".utf8).write(to: downloadedFile)
        library.remember(asked: downloadedTrack, fetched: downloadedTrack, file: downloadedFile)
        await waitUntil("the album count updates when a download is recorded") {
            albumRow(album)?.accessibilityLabel?.contains(L10n.trackCountPlural(1)) == true
        }
        let downloadedFirstIndex = try XCTUnwrap(page.view.renderedLabels.firstIndex { $0.contains(album.title) })
        let downloadedNextIndex = try XCTUnwrap(page.view.renderedLabels.firstIndex { $0.contains(nextAlbum.title) })
        XCTAssertLessThan(downloadedFirstIndex, downloadedNextIndex, "adding a download does not reorder Library albums")

        XCTAssertTrue(library.delete(downloadedTrack.videoId))
        await waitUntil("the album count updates when a download is removed") {
            albumRow(album)?.accessibilityLabel?.contains(L10n.trackCountPlural(0)) == true
        }
        let finalFirstIndex = try XCTUnwrap(page.view.renderedLabels.firstIndex { $0.contains(album.title) })
        let finalNextIndex = try XCTUnwrap(page.view.renderedLabels.firstIndex { $0.contains(nextAlbum.title) })
        XCTAssertLessThan(finalFirstIndex, finalNextIndex, "removing a download does not reorder Library albums")
    }

    func testAlbumDownloadCountSortsReorderLiveAsTracksAreAddedAndRemoved() async throws {
        await enableAccessibilityTree()
        let albums = [
            CollectionsFixtures.card("MPREb_sort_count_a", "Sort Album A"),
            CollectionsFixtures.card("MPREb_sort_count_b", "Sort Album B"),
            CollectionsFixtures.card("MPREb_sort_count_c", "Sort Album C"),
        ]
        let albumTracks = [
            [CollectionsFixtures.song("sort-a1", "Sort A Track 1"), CollectionsFixtures.song("sort-a2", "Sort A Track 2")],
            [CollectionsFixtures.song("sort-b1", "Sort B Track 1"), CollectionsFixtures.song("sort-b2", "Sort B Track 2")],
            [CollectionsFixtures.song("sort-c1", "Sort C Track 1"), CollectionsFixtures.song("sort-c2", "Sort C Track 2")],
        ]
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Albums", items: albums),
        ])
        for (album, tracks) in zip(albums, albumTracks) {
            service.allSongsById[album.browseId!] = tracks
        }
        let library = makeTestDownloadLibrary(self)
        let (model, _, _) = makeCollectionsTestModel(self, service: service, downloadLibrary: library)
        let page = await host(LibraryCategoryScreen(category: .albums), model: model, inScene: true, settle: 0.8)

        func albumOrder() -> [String] {
            let labels = page.view.renderedLabels
            return albums.compactMap { album -> (String, Int)? in
                guard let index = labels.firstIndex(where: { $0.contains(album.title) }) else { return nil }
                return (album.title, index)
            }.sorted { $0.1 < $1.1 }.map(\.0)
        }

        func expectOrder(_ expected: [String], _ description: String) async {
            await waitUntil(description) { albumOrder() == expected }
            XCTAssertEqual(albumOrder(), expected, description)
        }

        func selectSort(_ option: LibraryCategorySort) async throws {
            let sortMenu = await page.view.control(identifier: "library.category.sortFilter", label: "Sort and Filter")
            XCTAssertTrue(try XCTUnwrap(sortMenu, "the sort menu is missing").accessibilityActivate())
            let choice = await page.view.control(identifier: "", label: option.label)
            XCTAssertTrue(try XCTUnwrap(choice, "missing sort option \(option.label): \(page.view.renderedLabels)").accessibilityActivate())
        }

        await waitUntil("all album track lists resolve") {
            albums.allSatisfy { page.view.element(labelContaining: $0.title)?.accessibilityLabel?.contains(L10n.trackCountPlural(0)) == true }
        }
        try await selectSort(.downloadCountAscending)
        await expectOrder(["Sort Album A", "Sort Album B", "Sort Album C"], "ascending sort starts with the original order when counts tie")

        func save(_ song: Song) throws {
            let file = library.store.url(forRelativePath: "Tracks/\(song.videoId).m4a")
            try Data("downloaded \(song.videoId)".utf8).write(to: file)
            library.remember(asked: song, fetched: song, file: file)
        }

        try save(albumTracks[1][0])
        await expectOrder(["Sort Album A", "Sort Album C", "Sort Album B"], "ascending sort moves an album down after a download is added")
        try save(albumTracks[2][0])
        try save(albumTracks[2][1])
        await expectOrder(["Sort Album A", "Sort Album B", "Sort Album C"], "ascending sort reflects a higher downloaded-track count")

        XCTAssertTrue(library.delete(albumTracks[2][1].videoId))
        await expectOrder(["Sort Album A", "Sort Album B", "Sort Album C"], "equal counts preserve the original Library order")

        try await selectSort(.downloadCountDescending)
        await expectOrder(["Sort Album B", "Sort Album C", "Sort Album A"], "descending sort starts with the most downloaded albums")
        try save(albumTracks[2][1])
        await expectOrder(["Sort Album C", "Sort Album B", "Sort Album A"], "descending sort moves an album up after another download")

        XCTAssertTrue(library.delete(albumTracks[1][0].videoId))
        await expectOrder(["Sort Album C", "Sort Album A", "Sort Album B"], "descending sort reorders after a download is removed")
        XCTAssertTrue(library.delete(albumTracks[2][0].videoId))
        XCTAssertTrue(library.delete(albumTracks[2][1].videoId))
        await expectOrder(["Sort Album A", "Sort Album B", "Sort Album C"], "removing the remaining downloads restores the tie order")
    }

    func testAlbumCompletionFilterTracksLocalDownloadsAndPreservesTitleSort() async throws {
        await enableAccessibilityTree()
        let albumD = CollectionsFixtures.card("MPREb_completion_d", "Completion Album D")
        let albumB = CollectionsFixtures.card("MPREb_completion_b", "Completion Album B")
        let albumA = CollectionsFixtures.card("MPREb_completion_a", "Completion Album A")
        let albumC = CollectionsFixtures.card("MPREb_completion_c", "Completion Album C")
        let albums = [albumD, albumB, albumA, albumC]
        let tracksB = [CollectionsFixtures.song("completion-b1", "B Track 1"), CollectionsFixtures.song("completion-b2", "B Track 2")]
        let tracksC = [CollectionsFixtures.song("completion-c1", "C Track 1"), CollectionsFixtures.song("completion-c2", "C Track 2")]
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Albums", items: albums),
        ])
        let importedAlbumTrack = CollectionsFixtures.song("completion-a1", "A Track 1")
        service.allSongsById[albumD.browseId!] = [CollectionsFixtures.song("completion-d1", "D Track 1")]
        service.allSongsById[albumB.browseId!] = tracksB
        service.allSongsById[albumA.browseId!] = [importedAlbumTrack]
        service.allSongsById[albumC.browseId!] = tracksC
        let library = makeTestDownloadLibrary(self)
        let importedPath = "Imported/completion-imported.m4a"
        try Data("imported audio".utf8).write(to: library.store.url(forRelativePath: importedPath))
        library.rememberImported(SavedTrackRecord(
            videoId: importedAlbumTrack.videoId, title: importedAlbumTrack.title, artist: importedAlbumTrack.artist,
            path: importedPath, origin: .imported
        ))
        let (model, _, _) = makeCollectionsTestModel(self, service: service, downloadLibrary: library)
        let page = await host(LibraryCategoryScreen(category: .albums), model: model, inScene: true, settle: 0.8)

        func albumOrder() -> [String] {
            let labels = page.view.renderedLabels
            return albums.compactMap { album -> (String, Int)? in
                guard let index = labels.firstIndex(where: { $0.contains(album.title) }) else { return nil }
                return (album.title, index)
            }.sorted { $0.1 < $1.1 }.map(\.0)
        }

        func expectOrder(_ expected: [String], _ description: String) async {
            await waitUntil(description) { albumOrder() == expected }
            XCTAssertEqual(albumOrder(), expected, description)
        }

        func selectMenuOption(_ label: String) async throws {
            let menu = await page.view.control(identifier: "library.category.sortFilter", label: "Sort and Filter")
            XCTAssertTrue(try XCTUnwrap(menu, "the sort and filter menu is missing").accessibilityActivate())
            let option = await page.view.control(identifier: "", label: label)
            XCTAssertTrue(try XCTUnwrap(option, "missing menu option \(label): \(page.view.renderedLabels)").accessibilityActivate())
        }

        func save(_ song: Song) throws {
            let file = library.store.url(forRelativePath: "Tracks/completion-\(song.videoId).m4a")
            try Data("downloaded \(song.videoId)".utf8).write(to: file)
            library.remember(asked: song, fetched: song, file: file)
        }

        await waitUntil("all album track lists resolve") {
            albums.allSatisfy { page.view.element(labelContaining: $0.title)?.accessibilityLabel?.contains(L10n.trackCountPlural(0)) == true }
        }
        try await selectMenuOption(LibraryCategorySort.title.label)
        await expectOrder(["Completion Album A", "Completion Album B", "Completion Album C", "Completion Album D"], "title sort orders the albums before filtering")

        try await selectMenuOption(LibraryAlbumCompletionFilter.complete.label)
        await expectOrder([], "complete filter excludes albums without downloaded tracks")
        try save(tracksB[0])
        try save(tracksB[1])
        await expectOrder(["Completion Album B"], "a newly complete album appears immediately")
        try save(tracksC[0])
        await expectOrder(["Completion Album B"], "a partially downloaded album is not complete")
        try save(tracksC[1])
        await expectOrder(["Completion Album B", "Completion Album C"], "completion updates when the final track is downloaded")

        XCTAssertTrue(library.delete(tracksB[1].videoId))
        await expectOrder(["Completion Album C"], "removing a track removes an album from the complete results")
        try await selectMenuOption(LibraryAlbumCompletionFilter.partiallyDownloaded.label)
        await expectOrder(["Completion Album B"], "partial filter shows albums with some but not all tracks")
        XCTAssertTrue(library.delete(tracksB[0].videoId))
        await expectOrder([], "partial results update when the last local track is removed")

        try await selectMenuOption(LibraryAlbumCompletionFilter.notDownloaded.label)
        await expectOrder(["Completion Album A", "Completion Album B", "Completion Album D"], "not-downloaded results retain the selected title sort")
        XCTAssertTrue(library.delete(tracksC[0].videoId))
        XCTAssertTrue(library.delete(tracksC[1].videoId))
        await expectOrder(["Completion Album A", "Completion Album B", "Completion Album C", "Completion Album D"], "removing an album's remaining downloads updates the filter")
        try save(tracksB[0])
        await expectOrder(["Completion Album A", "Completion Album C", "Completion Album D"], "adding a local download removes the album from not-downloaded results")
    }

    func testLibraryAlbumProgressUpdatesForQueuedDownloadsCompletionAndCancellation() async throws {
        await enableAccessibilityTree()
        let albumID = "MPREb_active_progress"
        let album = CollectionsFixtures.card(albumID, "Active Progress Album")
        let tracks = [
            CollectionsFixtures.song("progress-track-a", "Progress Track A"),
            CollectionsFixtures.song("progress-track-b", "Progress Track B"),
            CollectionsFixtures.song("progress-track-c", "Progress Track C"),
        ]
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Albums", items: [album]),
        ])
        service.allSongsById[albumID] = tracks
        let library = makeTestDownloadLibrary(self)
        let network = FakeNetworkStatusProvider(.cellular)
        let (model, _, _) = makeCollectionsTestModel(
            self, service: service, downloadLibrary: library, network: network
        )
        defer { model.downloads.cancelAll() }
        let page = await host(LibraryCategoryScreen(category: .albums), model: model, inScene: true, settle: 0.8)

        func albumLabel() -> String? {
            page.view.element(labelContaining: album.title)?.accessibilityLabel
        }
        await waitUntil("the album's track list resolves") {
            albumLabel()?.contains(L10n.trackCountPlural(0)) == true
        }

        let target = DownloadTarget(id: albumID, title: album.title, subtitle: album.subtitle)
        XCTAssertEqual(model.downloads.download(tracks, as: target).queued, tracks.count)
        await waitUntil("queued album tracks show completed progress") {
            albumLabel()?.contains("0 / 3") == true
        }

        let more = await page.view.control(identifier: "library.category.more", label: L10n.more)
        XCTAssertTrue(try XCTUnwrap(more, "the layout menu is missing: \(page.view.renderedLabels)").accessibilityActivate())
        let grid = await page.view.control(identifier: "", label: "Grid")
        XCTAssertTrue(try XCTUnwrap(grid, "the Grid choice is missing: \(page.view.renderedLabels)").accessibilityActivate())
        await waitUntil("the grid card keeps showing active progress") {
            page.view.element(labelContaining: album.title)?.accessibilityLabel?.contains("0 / 3") == true
        }

        let completedPath = "Tracks/progress-completed.m4a"
        let completedFile = library.store.url(forRelativePath: completedPath)
        try Data("completed track".utf8).write(to: completedFile)
        library.remember(asked: tracks[0], fetched: tracks[0], file: completedFile)
        model.downloads.cancel(tracks[0].videoId)
        await waitUntil("a completed track advances the album progress") {
            page.view.element(labelContaining: album.title)?.accessibilityLabel?.contains("1 / 3") == true
        }

        model.downloads.cancelAll()
        await waitUntil("canceling the remaining tracks restores the downloaded-track count") {
            page.view.element(labelContaining: album.title)?.accessibilityLabel?.contains(L10n.trackCountPlural(1)) == true
                && page.view.element(labelContaining: album.title)?.accessibilityLabel?.contains("1 / 3") != true
        }
    }

    func testAlbumDownloadProgressCountsQueuedAndRunningTracksAndHidesAfterCancellation() {
        let ids = ["progress-a", "progress-b", "progress-c"]
        let downloadedIDs: Set<String> = [ids[0]]

        XCTAssertEqual(
            LibraryAlbumDownloadProgress.current(
                trackIDs: ids, downloadedIDs: downloadedIDs, activeDownloads: [ids[1]: .queued]
            ),
            LibraryAlbumDownloadProgress(completed: 1, total: 3)
        )
        XCTAssertEqual(
            LibraryAlbumDownloadProgress.current(
                trackIDs: ids, downloadedIDs: downloadedIDs, activeDownloads: [ids[2]: .running(fraction: 0.42)]
            ),
            LibraryAlbumDownloadProgress(completed: 1, total: 3)
        )
        XCTAssertNil(LibraryAlbumDownloadProgress.current(
            trackIDs: ids, downloadedIDs: downloadedIDs, activeDownloads: ["other-album-track": .queued]
        ), "an unrelated queued track does not activate album progress")
        XCTAssertNil(LibraryAlbumDownloadProgress.current(
            trackIDs: ids, downloadedIDs: downloadedIDs, activeDownloads: [ids[1]: .failed(reason: "Failed")]
        ), "failed tracks are not active progress")
        XCTAssertNil(LibraryAlbumDownloadProgress.current(
            trackIDs: ids, downloadedIDs: downloadedIDs, activeDownloads: [:]
        ), "canceled or completed queues fall back to the saved-track count")
    }

    func testSelectedLibraryAlbumsDownloadInLibraryOrderWithReleaseTargets() async throws {
        await enableAccessibilityTree()
        let firstAlbumID = "MPREb_batch_first"
        let secondAlbumID = "MPREb_batch_second"
        let firstAlbum = ShelfItem(title: "Album First", subtitle: "Artist First", thumbnailUrl: "https://example.com/first.jpg",
                                   videoId: nil, browseId: firstAlbumID)
        let secondAlbum = ShelfItem(title: "Album Second", subtitle: "Artist Second", thumbnailUrl: "https://example.com/second.jpg",
                                    videoId: nil, browseId: secondAlbumID)
        let firstTracks = [CollectionsFixtures.song("first-track-1", "First Track 1"),
                           CollectionsFixtures.song("first-track-2", "First Track 2")]
        let secondTracks = [CollectionsFixtures.song("second-track-1", "Second Track 1")]
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Albums", items: [firstAlbum, secondAlbum]),
        ])
        service.allSongsById[firstAlbumID] = firstTracks
        service.allSongsById[secondAlbumID] = secondTracks
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        var batches: [([Song], DownloadTarget?)] = []
        store.enqueueDownloads = { songs, target in batches.append((songs, target)) }
        let page = await host(LibraryCategoryScreen(category: .albums), model: model, inScene: true, settle: 0.8)
        await waitUntil("the album rows are visible") { page.view.renderedLabels.contains(secondAlbum.title) }

        func select(_ album: ShelfItem) throws {
            let row = try XCTUnwrap(page.view.element(labelContaining: album.title), "missing \(album.title): \(page.view.renderedLabels)")
            XCTAssertTrue(row.accessibilityActivate(), "\(album.title) did not toggle selection")
        }

        let beginSelection = await page.view.control(identifier: "library.category.selectAlbums", label: "Select Albums")
        XCTAssertTrue(try XCTUnwrap(beginSelection).accessibilityActivate())
        try select(secondAlbum)
        await waitUntil("the first album is selected") { page.view.renderedLabels.contains("1 \(L10n.selected)") }

        let clearFound = await page.view.control(identifier: "library.category.albumSelectionClear", label: L10n.clear)
        XCTAssertTrue(try XCTUnwrap(clearFound).accessibilityActivate())
        await waitUntil("Clear removes the album selection") { page.view.renderedLabels.contains("0 \(L10n.selected)") }
        try select(secondAlbum)
        try select(firstAlbum)
        await waitUntil("both albums are selected") { page.view.renderedLabels.contains("2 \(L10n.selected)") }

        let cancelFound = await page.view.control(identifier: "library.category.albumSelectionCancel", label: L10n.cancel)
        XCTAssertTrue(try XCTUnwrap(cancelFound).accessibilityActivate())
        await waitUntil("Cancel exits album selection") { page.view.renderedLabels.contains("Select Albums") }
        XCTAssertTrue(batches.isEmpty, "cancelling does not enqueue downloads")

        let reselect = await page.view.control(identifier: "library.category.selectAlbums", label: "Select Albums")
        XCTAssertTrue(try XCTUnwrap(reselect).accessibilityActivate())
        try select(secondAlbum)
        try select(firstAlbum)
        await waitUntil("both albums are selected again") { page.view.renderedLabels.contains("2 \(L10n.selected)") }
        let downloadFound = await page.view.control(identifier: "library.category.albumSelectionDownload", label: L10n.download)
        XCTAssertTrue(try XCTUnwrap(downloadFound).accessibilityActivate())

        await waitUntil("each album is queued with its own release target") { batches.count == 2 }
        XCTAssertEqual(batches.map { $0.0.map(\.videoId) }, [firstTracks.map(\.videoId), secondTracks.map(\.videoId)])
        XCTAssertEqual(batches.map { $0.1?.id }, [firstAlbumID, secondAlbumID], "album order follows Library order, not selection order")
        XCTAssertEqual(batches.map { $0.1?.title }, [firstAlbum.title, secondAlbum.title])
        XCTAssertEqual(batches.map { $0.1?.subtitle }, [firstAlbum.subtitle, secondAlbum.subtitle])
        XCTAssertEqual(batches.map { $0.1?.thumbnailUrl }, [firstAlbum.thumbnailUrl, secondAlbum.thumbnailUrl])
        XCTAssertEqual(batches.map { $0.1?.playlist }, [false, false])
        await waitUntil("batch download exits selection mode") { page.view.renderedLabels.contains("Select Albums") }
    }

    func testSelectedLibraryAlbumsRemoveOnlyDownloadedTracksInLibraryOrder() async throws {
        await enableAccessibilityTree()
        let firstID = "MPREb_remove_first"
        let secondID = "MPREb_remove_second"
        let untouchedID = "MPREb_remove_untouched"
        let firstAlbum = ShelfItem(title: "Remove Album First", subtitle: "Artist First", thumbnailUrl: nil,
                                   videoId: nil, browseId: firstID)
        let secondAlbum = ShelfItem(title: "Remove Album Second", subtitle: "Artist Second", thumbnailUrl: nil,
                                    videoId: nil, browseId: secondID)
        let untouchedAlbum = ShelfItem(title: "Untouched Album", subtitle: "Artist Third", thumbnailUrl: nil,
                                       videoId: nil, browseId: untouchedID)
        let firstDownloaded = CollectionsFixtures.song("remove-first-downloaded", "First Downloaded Track")
        let firstNotDownloaded = CollectionsFixtures.song("remove-first-online", "First Online Track")
        let secondDownloaded = CollectionsFixtures.song("remove-second-downloaded", "Second Downloaded Track")
        let untouchedDownloaded = CollectionsFixtures.song("remove-untouched-downloaded", "Untouched Downloaded Track")
        let remoteLiked = CollectionsFixtures.song("remove-remote-liked", "Remote Like")
        let remoteLibrary = CollectionsFixtures.song("remove-remote-library", "Remote Library Track")
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [remoteLiked], librarySongs: [remoteLibrary], shelves: [
            HomeShelf(title: "Albums", items: [firstAlbum, secondAlbum, untouchedAlbum]),
        ])
        service.allSongsById[secondID] = [secondDownloaded]
        service.allSongsById[untouchedID] = [untouchedDownloaded]
        let library = try makeTestDownloadedLibrary([firstDownloaded, secondDownloaded, untouchedDownloaded], test: self)
        let imported = try await importTones(1, into: library, test: self)[0]
        service.allSongsById[firstID] = [firstDownloaded, firstNotDownloaded, imported]
        let (model, store, _) = makeCollectionsTestModel(self, service: service, downloadLibrary: library)
        model.likeState.set(.like, for: remoteLiked.videoId)
        let page = await host(LibraryCategoryScreen(category: .albums), model: model, inScene: true, settle: 0.8)
        await waitUntil("the album rows are visible") { page.view.renderedLabels.contains(untouchedAlbum.title) }

        func select(_ album: ShelfItem) throws {
            let row = try XCTUnwrap(page.view.element(labelContaining: album.title), "missing \(album.title): \(page.view.renderedLabels)")
            XCTAssertTrue(row.accessibilityActivate(), "\(album.title) did not toggle selection")
        }

        let beginSelection = await page.view.control(identifier: "library.category.selectAlbums", label: "Select Albums")
        XCTAssertTrue(try XCTUnwrap(beginSelection).accessibilityActivate())
        try select(secondAlbum)
        try select(firstAlbum)
        await waitUntil("both albums are selected") { page.view.renderedLabels.contains("2 \(L10n.selected)") }
        let remove = await page.view.control(
            identifier: "library.category.albumSelectionRemoveDownloads", label: "Remove Downloaded Tracks"
        )
        XCTAssertTrue(try XCTUnwrap(remove).accessibilityActivate())

        await waitUntil("only selected album downloads are removed") {
            Set(library.records.keys) == Set([untouchedDownloaded.videoId, imported.videoId])
                && service.calls.filter { $0.hasPrefix("all:") } == ["all:\(firstID)", "all:\(secondID)"]
        }
        XCTAssertFalse(library.isDownloaded(firstDownloaded.videoId))
        XCTAssertFalse(library.isDownloaded(secondDownloaded.videoId))
        XCTAssertTrue(library.isDownloaded(firstNotDownloaded.videoId) == false, "an online-only album track stays absent")
        XCTAssertEqual(library.records[imported.videoId]?.origin, .imported, "removal leaves imported audio untouched")
        XCTAssertTrue(library.isDownloaded(untouchedDownloaded.videoId), "an unselected album's local track remains")
        XCTAssertEqual(store.library.value?.likedSongs.map(\.videoId), [remoteLiked.videoId])
        XCTAssertEqual(store.library.value?.librarySongs.map(\.videoId), [remoteLibrary.videoId])
        XCTAssertEqual(model.likeState.status(for: remoteLiked.videoId), .like)
        XCTAssertTrue(service.libraryTokens.isEmpty, "local removal does not change remote library state")
    }

    func testAddSelectedLibraryAlbumsOpensPickerInAlbumAndTrackOrderAndKeepsSelectionOnDismiss() async throws {
        await enableAccessibilityTree()
        let firstID = "MPREb_picker_first"
        let secondID = "MPREb_picker_second"
        let firstAlbum = ShelfItem(title: "Picker Album First", subtitle: "Artist First", thumbnailUrl: nil,
                                   videoId: nil, browseId: firstID)
        let secondAlbum = ShelfItem(title: "Picker Album Second", subtitle: "Artist Second", thumbnailUrl: nil,
                                    videoId: nil, browseId: secondID)
        let firstTracks = [CollectionsFixtures.song("album-picker-first-1", "First Track 1"),
                           CollectionsFixtures.song("album-picker-first-2", "First Track 2")]
        let secondTracks = [CollectionsFixtures.song("album-picker-second-1", "Second Track 1")]
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Albums", items: [firstAlbum, secondAlbum]),
        ])
        service.allSongsById[firstID] = firstTracks
        service.allSongsById[secondID] = secondTracks
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        let page = await host(LibraryCategoryScreen(category: .albums), model: model, inScene: true, settle: 0.8)
        await waitUntil("the album rows are visible") { page.view.renderedLabels.contains(secondAlbum.title) }

        func select(_ album: ShelfItem) throws {
            let row = try XCTUnwrap(page.view.element(labelContaining: album.title), "missing \(album.title): \(page.view.renderedLabels)")
            XCTAssertTrue(row.accessibilityActivate(), "\(album.title) did not toggle selection")
        }

        let beginSelection = await page.view.control(identifier: "library.category.selectAlbums", label: "Select Albums")
        XCTAssertTrue(try XCTUnwrap(beginSelection).accessibilityActivate())
        try select(secondAlbum)
        try select(firstAlbum)
        await waitUntil("both albums are selected") { page.view.renderedLabels.contains("2 \(L10n.selected)") }

        let addFound = await page.view.control(identifier: "library.category.albumSelectionAddToPlaylist", label: L10n.addToPlaylist)
        XCTAssertTrue(try XCTUnwrap(addFound).accessibilityActivate())
        await waitUntil("the picker receives each album's tracks in Library order") {
            if case .playlistPicker(let songs) = model.router.sheet {
                return songs.map(\.videoId) == (firstTracks + secondTracks).map(\.videoId)
            }
            return false
        }
        XCTAssertEqual(service.calls.filter { $0.hasPrefix("all:") }, ["all:\(firstID)", "all:\(secondID)"],
                       "album tracks resolve sequentially in Library order")
        XCTAssertTrue(page.view.renderedLabels.contains("2 \(L10n.selected)"), "opening the picker keeps selection mode active")

        model.router.dismissSheet()
        XCTAssertTrue(page.view.renderedLabels.contains("2 \(L10n.selected)"), "dismissing the picker without choosing a playlist keeps the selection")
    }

    func testSelectedLibraryAlbumsPlayNextInLibraryOrderAndExitSelection() async throws {
        await enableAccessibilityTree()
        let firstID = "MPREb_queue_next_first"
        let secondID = "MPREb_queue_next_second"
        let firstAlbum = CollectionsFixtures.card(firstID, "Queue Next Album First")
        let secondAlbum = CollectionsFixtures.card(secondID, "Queue Next Album Second")
        let firstTracks = [CollectionsFixtures.song("queue-next-first-1", "First Track 1"),
                           CollectionsFixtures.song("queue-next-first-2", "First Track 2")]
        let secondTracks = [CollectionsFixtures.song("queue-next-second-1", "Second Track 1")]
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Albums", items: [firstAlbum, secondAlbum]),
        ])
        service.allSongsById[firstID] = firstTracks
        service.allSongsById[secondID] = secondTracks
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        let harness = PlayerHarness(test: self)
        harness.settings.swipeToPlayNext = true
        let page = await host(LibraryCategoryScreen(category: .albums), model: model, player: harness.player,
                              inScene: true, settle: 0.8)
        let nowPlaying = CollectionsFixtures.song("queue-next-current", "Now Playing")
        harness.player.play([nowPlaying])
        await waitUntil("the current track is ready") { harness.player.currentSong?.videoId == nowPlaying.videoId }
        await waitUntil("the album rows are visible") { page.view.renderedLabels.contains(secondAlbum.title) }

        let begin = await page.view.control(identifier: "library.category.selectAlbums", label: "Select Albums")
        XCTAssertTrue(try XCTUnwrap(begin).accessibilityActivate())
        for album in [secondAlbum, firstAlbum] {
            let row = try XCTUnwrap(page.view.element(labelContaining: album.title))
            XCTAssertTrue(row.accessibilityActivate())
        }
        await waitUntil("both albums are selected") { page.view.renderedLabels.contains("2 \(L10n.selected)") }

        let playNext = await page.view.control(
            identifier: "library.category.selectionQueuePreferred", label: L10n.playNext
        )
        XCTAssertTrue(try XCTUnwrap(playNext, "Play Next should be preferred: \(page.view.renderedLabels)").accessibilityActivate())
        let addToQueue = await page.view.control(
            identifier: "library.category.selectionQueueAlternate", label: L10n.addToQueue
        )
        XCTAssertNotNil(addToQueue, "Add to Queue remains available as the alternate action")

        await waitUntil("album tracks resolve in Library and track order and play next") {
            service.calls.filter { $0.hasPrefix("all:") } == ["all:\(firstID)", "all:\(secondID)"]
                && harness.player.songs.map(\.videoId) == [nowPlaying.videoId] + firstTracks.map(\.videoId) + secondTracks.map(\.videoId)
        }
        await waitUntil("Play Next exits album selection mode") { page.view.renderedLabels.contains("Select Albums") }
    }

    func testSelectedLibraryAlbumsUseSwipePreferenceForAddToQueue() async throws {
        await enableAccessibilityTree()
        let firstID = "MPREb_queue_end_first"
        let secondID = "MPREb_queue_end_second"
        let firstAlbum = CollectionsFixtures.card(firstID, "Queue Album First")
        let secondAlbum = CollectionsFixtures.card(secondID, "Queue Album Second")
        let firstTracks = [CollectionsFixtures.song("queue-end-first-1", "First Track 1"),
                           CollectionsFixtures.song("queue-end-first-2", "First Track 2")]
        let secondTracks = [CollectionsFixtures.song("queue-end-second-1", "Second Track 1")]
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Albums", items: [firstAlbum, secondAlbum]),
        ])
        service.allSongsById[firstID] = firstTracks
        service.allSongsById[secondID] = secondTracks
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        let harness = PlayerHarness(test: self)
        harness.settings.swipeToPlayNext = false
        let page = await host(LibraryCategoryScreen(category: .albums), model: model, player: harness.player,
                              inScene: true, settle: 0.8)
        let nowPlaying = CollectionsFixtures.song("queue-end-current", "Now Playing")
        let alreadyQueued = CollectionsFixtures.song("queue-end-existing", "Already Queued")
        harness.player.play([nowPlaying])
        await waitUntil("the current track is ready") { harness.player.currentSong?.videoId == nowPlaying.videoId }
        harness.player.addToQueue([alreadyQueued])
        await waitUntil("the existing track is queued") { harness.player.sections.user.count == 1 }
        await waitUntil("the album rows are visible") { page.view.renderedLabels.contains(secondAlbum.title) }

        let begin = await page.view.control(identifier: "library.category.selectAlbums", label: "Select Albums")
        XCTAssertTrue(try XCTUnwrap(begin).accessibilityActivate())
        for album in [secondAlbum, firstAlbum] {
            let row = try XCTUnwrap(page.view.element(labelContaining: album.title))
            XCTAssertTrue(row.accessibilityActivate())
        }
        await waitUntil("both albums are selected") { page.view.renderedLabels.contains("2 \(L10n.selected)") }

        let addToQueue = await page.view.control(
            identifier: "library.category.selectionQueuePreferred", label: L10n.addToQueue
        )
        XCTAssertTrue(try XCTUnwrap(addToQueue, "Add to Queue should be preferred: \(page.view.renderedLabels)").accessibilityActivate())
        let playNext = await page.view.control(
            identifier: "library.category.selectionQueueAlternate", label: L10n.playNext
        )
        XCTAssertNotNil(playNext, "Play Next remains available as the alternate action")

        await waitUntil("album tracks resolve in Library and track order and join the queue") {
            service.calls.filter { $0.hasPrefix("all:") } == ["all:\(firstID)", "all:\(secondID)"]
                && harness.player.songs.map(\.videoId) == [nowPlaying.videoId, alreadyQueued.videoId]
                    + firstTracks.map(\.videoId) + secondTracks.map(\.videoId)
        }
        await waitUntil("Add to Queue exits album selection mode") { page.view.renderedLabels.contains("Select Albums") }
    }

    func testSelectedLibraryPlaylistsDownloadInLibraryOrderWithTargetsAndSkipDevicePlaylists() async throws {
        await enableAccessibilityTree()
        let firstID = "VLPL_batch_first"
        let secondID = "VLPL_batch_second"
        let firstPlaylist = ShelfItem(title: "Playlist First", subtitle: "Artist First", thumbnailUrl: "https://example.com/playlist-first.jpg",
                                      videoId: nil, browseId: firstID)
        let secondPlaylist = ShelfItem(title: "Playlist Second", subtitle: "Artist Second", thumbnailUrl: "https://example.com/playlist-second.jpg",
                                       videoId: nil, browseId: secondID)
        let firstTracks = [CollectionsFixtures.song("playlist-first-1", "First Track 1"),
                           CollectionsFixtures.song("playlist-first-2", "First Track 2")]
        let secondTracks = [CollectionsFixtures.song("playlist-second-1", "Second Track 1")]
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Playlists", items: [firstPlaylist, secondPlaylist]),
        ])
        service.allSongsById[firstID] = firstTracks
        service.allSongsById[secondID] = secondTracks
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        let devicePlaylist = store.saveDevicePlaylist(title: "Device Only", songs: [CollectionsFixtures.song("device-only", "Local Track")])
        var batches: [([Song], DownloadTarget?)] = []
        store.enqueueDownloads = { songs, target in batches.append((songs, target)) }
        let page = await host(LibraryCategoryScreen(category: .playlists), model: model, inScene: true, settle: 0.8)
        await waitUntil("online and device-only playlists are visible") {
            page.view.renderedLabels.contains(firstPlaylist.title)
                && page.view.renderedLabels.contains(secondPlaylist.title)
                && page.view.renderedLabels.contains(devicePlaylist.title)
        }

        func select(_ playlist: ShelfItem) throws {
            let row = try XCTUnwrap(page.view.element(labelContaining: playlist.title), "missing \(playlist.title): \(page.view.renderedLabels)")
            XCTAssertTrue(row.accessibilityActivate(), "\(playlist.title) did not toggle selection")
        }

        let beginSelection = await page.view.control(identifier: "library.category.selectPlaylists", label: "Select Playlists")
        XCTAssertTrue(try XCTUnwrap(beginSelection).accessibilityActivate())
        try select(secondPlaylist)
        await waitUntil("the first online playlist is selected") { page.view.renderedLabels.contains("1 \(L10n.selected)") }

        let deviceRow = try XCTUnwrap(page.view.element(labelContaining: devicePlaylist.title), "device playlist missing from selection mode")
        XCTAssertTrue(deviceRow.accessibilityActivate(), "the device playlist remains navigable")
        XCTAssertTrue(page.view.renderedLabels.contains("1 \(L10n.selected)"), "device-only playlists are not selectable")

        let clearFound = await page.view.control(identifier: "library.category.playlistSelectionClear", label: L10n.clear)
        XCTAssertTrue(try XCTUnwrap(clearFound).accessibilityActivate())
        await waitUntil("Clear removes the playlist selection") { page.view.renderedLabels.contains("0 \(L10n.selected)") }
        try select(secondPlaylist)
        try select(firstPlaylist)
        await waitUntil("both online playlists are selected") { page.view.renderedLabels.contains("2 \(L10n.selected)") }

        let cancelFound = await page.view.control(identifier: "library.category.playlistSelectionCancel", label: L10n.cancel)
        XCTAssertTrue(try XCTUnwrap(cancelFound).accessibilityActivate())
        await waitUntil("Cancel exits playlist selection") { page.view.renderedLabels.contains("Select Playlists") }
        XCTAssertTrue(batches.isEmpty, "cancelling does not enqueue downloads")

        let reselect = await page.view.control(identifier: "library.category.selectPlaylists", label: "Select Playlists")
        XCTAssertTrue(try XCTUnwrap(reselect).accessibilityActivate())
        try select(secondPlaylist)
        try select(firstPlaylist)
        await waitUntil("both playlists are selected again") { page.view.renderedLabels.contains("2 \(L10n.selected)") }
        let downloadFound = await page.view.control(identifier: "library.category.playlistSelectionDownload", label: L10n.download)
        XCTAssertTrue(try XCTUnwrap(downloadFound).accessibilityActivate())

        await waitUntil("each playlist is fetched and queued with its own target") { batches.count == 2 }
        XCTAssertEqual(service.calls.filter { $0.hasPrefix("all:") }, ["all:\(firstID)", "all:\(secondID)"],
                       "playlists are resolved sequentially in Library order, not tap order")
        XCTAssertEqual(batches.map { $0.0.map(\.videoId) }, [firstTracks.map(\.videoId), secondTracks.map(\.videoId)],
                       "track order within each playlist is preserved")
        XCTAssertEqual(batches.map { $0.1?.id }, [firstID, secondID])
        XCTAssertEqual(batches.map { $0.1?.title }, [firstPlaylist.title, secondPlaylist.title])
        XCTAssertEqual(batches.map { $0.1?.subtitle }, [firstPlaylist.subtitle, secondPlaylist.subtitle])
        XCTAssertEqual(batches.map { $0.1?.thumbnailUrl }, [firstPlaylist.thumbnailUrl, secondPlaylist.thumbnailUrl])
        XCTAssertEqual(batches.map { $0.1?.playlist }, [true, true])
        await waitUntil("batch download exits selection mode") { page.view.renderedLabels.contains("Select Playlists") }
    }

    func testLibrarySongsCanBeSelectedAndDownloadedInCurrentOrder() async throws {
        await enableAccessibilityTree()
        let first = CollectionsFixtures.song("library-first", "Library First")
        let second = CollectionsFixtures.song("library-second", "Library Second")
        let third = CollectionsFixtures.song("library-third", "Library Third")
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [first, second], librarySongs: [third], shelves: [])
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        var enqueued: [[Song]] = []
        var targets: [DownloadTarget?] = []
        store.enqueueDownloads = { songs, target in
            enqueued.append(songs)
            targets.append(target)
        }
        let harness = PlayerHarness(test: self)
        let page = await host(LibraryCategoryScreen(category: .songs), model: model, player: harness.player,
                              inScene: true, settle: 0.8)
        await waitUntil("the Library Songs rows are visible") {
            page.view.renderedLabels.contains { $0.contains(third.title) }
        }

        let selectFound = await page.view.control(identifier: "library.category.select", label: "Select Songs")
        let selectButton = try XCTUnwrap(selectFound, "the selection control is missing: \(page.view.renderedLabels)")
        XCTAssertTrue(selectButton.accessibilityActivate())

        func select(_ song: Song) throws {
            let row = try XCTUnwrap(page.view.element(labelContaining: song.title), "missing \(song.title): \(page.view.renderedLabels)")
            XCTAssertTrue(row.accessibilityActivate(), "\(song.title) did not toggle selection")
        }
        try select(third)
        await waitUntil("the first song is selected") { page.view.renderedLabels.contains("1 \(L10n.selected)") }
        try select(first)
        await waitUntil("the selected count is shown") { page.view.renderedLabels.contains("2 \(L10n.selected)") }

        let selectAllFound = await page.view.control(identifier: "library.category.selectAll", label: L10n.selectAll)
        let selectAllButton = try XCTUnwrap(selectAllFound, "Select All is missing: \(page.view.renderedLabels)")
        XCTAssertTrue(selectAllButton.accessibilityActivate())
        await waitUntil("Select All adds the remaining visible song") { page.view.renderedLabels.contains("3 \(L10n.selected)") }
        let allSelectedFound = await page.view.control(identifier: "library.category.selectAll", label: L10n.selectAll)
        let allSelectedButton = try XCTUnwrap(allSelectedFound, "Select All disappeared: \(page.view.renderedLabels)")
        XCTAssertFalse(allSelectedButton.accessibilityActivate(), "Select All is disabled when every visible song is selected")

        let downloadFound = await page.view.control(identifier: "library.category.selectionDownload", label: L10n.download)
        let downloadButton = try XCTUnwrap(downloadFound, "the Download selection action is missing: \(page.view.renderedLabels)")
        XCTAssertTrue(downloadButton.accessibilityActivate())
        XCTAssertEqual(enqueued.first?.map(\.videoId), [first.videoId, second.videoId, third.videoId], "the batch follows the Library's song order, not tap order")
        XCTAssertEqual(targets.count, 1)
        if let target = targets.first { XCTAssertNil(target, "individual Library songs are queued without a release target") }
        await waitUntil("selection mode closes after enqueuing") { page.view.renderedLabels.contains("Select Songs") }

        let playbackRow = try XCTUnwrap(page.view.element(labelContaining: second.title))
        XCTAssertTrue(playbackRow.accessibilityActivate(), "normal row playback remains available after selection mode")
        await waitUntil("the selected row's selection mode has ended and playback starts") {
            harness.player.currentSong?.videoId == second.videoId
        }
        XCTAssertEqual(harness.player.songs.map(\.videoId), [first.videoId, second.videoId, third.videoId])
    }

    func testSelectAllDownloadedSongsSelectsRowsAndDisablesWhenComplete() async throws {
        await enableAccessibilityTree()
        let first = CollectionsFixtures.song("select-all-downloaded-a", "Downloaded A")
        let second = CollectionsFixtures.song("select-all-downloaded-b", "Downloaded B")
        let library = try makeTestDownloadedLibrary([first, second], test: self)
        let (model, _, _) = makeCollectionsTestModel(self, downloadLibrary: library)
        let page = await host(LibraryCategoryScreen(category: .downloaded), model: model, inScene: true, settle: 0.8)
        await waitUntil("the Downloaded category rows are visible") {
            page.view.renderedLabels.contains(first.title) && page.view.renderedLabels.contains(second.title)
        }

        let begin = await page.view.control(identifier: "library.category.selectDownloadedSongs", label: "Select Downloaded Songs")
        XCTAssertTrue(try XCTUnwrap(begin).accessibilityActivate())
        let selectAll = await page.view.control(identifier: "library.category.downloadedSelectAll", label: L10n.selectAll)
        XCTAssertTrue(try XCTUnwrap(selectAll, "Select All is missing: \(page.view.renderedLabels)").accessibilityActivate())
        await waitUntil("Select All selects every visible download") {
            page.view.renderedLabels.contains("2 \(L10n.selected)")
        }
        let allSelected = await page.view.control(identifier: "library.category.downloadedSelectAll", label: L10n.selectAll)
        XCTAssertFalse(try XCTUnwrap(allSelected).accessibilityActivate(), "Select All is disabled once every visible download is selected")
    }

    func testDownloadedSongsCanBeClearedCanceledAndRemovedWithoutChangingRemoteLibraryOrLikes() async throws {
        await enableAccessibilityTree()
        let kept = CollectionsFixtures.song("download-kept", "Kept Download")
        let removedOne = CollectionsFixtures.song("download-removed-one", "Removed Download One")
        let removedTwo = CollectionsFixtures.song("download-removed-two", "Removed Download Two")
        let remoteLiked = CollectionsFixtures.song("remote-liked", "Remote Like")
        let remoteLibrary = CollectionsFixtures.song("remote-library", "Remote Library Song")
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [remoteLiked], librarySongs: [remoteLibrary], shelves: [])
        let library = try makeTestDownloadedLibrary([kept, removedOne, removedTwo], test: self)
        let (model, store, _) = makeCollectionsTestModel(self, service: service, downloadLibrary: library)
        model.likeState.set(.like, for: remoteLiked.videoId)
        let harness = PlayerHarness(test: self)
        let page = await host(LibraryCategoryScreen(category: .downloaded), model: model, player: harness.player,
                              inScene: true, settle: 0.8)
        await waitUntil("the downloaded songs are visible") {
            page.view.renderedLabels.contains(kept.title)
                && page.view.renderedLabels.contains(removedOne.title)
                && page.view.renderedLabels.contains(removedTwo.title)
        }

        func select(_ song: Song) throws {
            let row = try XCTUnwrap(page.view.element(labelContaining: song.title), "missing \(song.title): \(page.view.renderedLabels)")
            XCTAssertTrue(row.accessibilityActivate(), "\(song.title) did not toggle selection")
        }

        let begin = await page.view.control(identifier: "library.category.selectDownloadedSongs", label: "Select Downloaded Songs")
        XCTAssertTrue(try XCTUnwrap(begin, "the downloaded selection control is missing: \(page.view.renderedLabels)").accessibilityActivate())
        try select(removedOne)
        await waitUntil("one local download is selected") { page.view.renderedLabels.contains("1 \(L10n.selected)") }

        let clear = await page.view.control(identifier: "library.category.downloadedSelectionClear", label: L10n.clear)
        XCTAssertTrue(try XCTUnwrap(clear).accessibilityActivate())
        await waitUntil("Clear leaves selection mode active with no selected rows") {
            page.view.renderedLabels.contains("0 \(L10n.selected)")
        }
        try select(removedOne)
        let cancel = await page.view.control(identifier: "library.category.downloadedSelectionCancel", label: L10n.cancel)
        XCTAssertTrue(try XCTUnwrap(cancel).accessibilityActivate())
        await waitUntil("Cancel exits downloaded selection mode") {
            page.view.accessibleControls(identifier: "library.category.selectDownloadedSongs", label: "Select Downloaded Songs").isEmpty == false
        }
        XCTAssertTrue(page.view.renderedLabels.contains(removedOne.title), "Cancel does not remove a download")

        let normalRow = try XCTUnwrap(page.view.element(labelContaining: kept.title))
        XCTAssertTrue(normalRow.accessibilityActivate(), "normal row playback remains available outside selection mode")
        await waitUntil("the normal row starts playback") { harness.player.currentSong?.videoId == kept.videoId }

        let reselect = await page.view.control(identifier: "library.category.selectDownloadedSongs", label: "Select Downloaded Songs")
        XCTAssertTrue(try XCTUnwrap(reselect).accessibilityActivate())
        try select(removedOne)
        try select(removedTwo)
        await waitUntil("both chosen downloads are selected") { page.view.renderedLabels.contains("2 \(L10n.selected)") }
        func confirmationButton(identifier: String, label: String) -> NSObject? {
            if let button = page.view.accessibleControls(identifier: identifier, label: label).first { return button }
            var controller = page.view.window?.rootViewController
            while let presented = controller {
                if let button = presented.view.accessibleControls(identifier: identifier, label: label).first { return button }
                controller = presented.presentedViewController
            }
            return nil
        }

        let delete = await page.view.control(identifier: "library.category.downloadedSelectionDelete", label: L10n.delete)
        XCTAssertTrue(try XCTUnwrap(delete, "the delete action is missing: \(page.view.renderedLabels)").accessibilityActivate())
        let confirmationCancelID = "library.category.cancelDownloadedSelectionDelete"
        await waitUntil("the native deletion confirmation appears") {
            confirmationButton(identifier: confirmationCancelID, label: L10n.cancel) != nil
        }
        XCTAssertEqual(Set(library.records.keys), Set([kept.videoId, removedOne.videoId, removedTwo.videoId]),
                       "opening the confirmation does not remove files")
        XCTAssertTrue(page.view.renderedLabels.contains("2 \(L10n.selected)"), "the selection remains while confirmation is open")
        let cancelConfirmation = try XCTUnwrap(confirmationButton(identifier: confirmationCancelID, label: L10n.cancel))
        XCTAssertTrue(cancelConfirmation.accessibilityActivate())
        await waitUntil("Cancel closes the confirmation") {
            confirmationButton(identifier: confirmationCancelID, label: L10n.cancel) == nil
        }
        XCTAssertEqual(Set(library.records.keys), Set([kept.videoId, removedOne.videoId, removedTwo.videoId]))
        XCTAssertTrue(page.view.renderedLabels.contains("2 \(L10n.selected)"), "Cancel leaves the selection intact")

        let expectedFreedBytes = library.store.size(relativePath: "Tracks/test-1.m4a")
            + library.store.size(relativePath: "Tracks/test-2.m4a")
        let retryDelete = await page.view.control(identifier: "library.category.downloadedSelectionDelete", label: L10n.delete)
        XCTAssertTrue(try XCTUnwrap(retryDelete).accessibilityActivate())
        let confirmationDeleteID = "library.category.confirmDownloadedSelectionDelete"
        await waitUntil("the destructive confirmation action appears") {
            confirmationButton(identifier: confirmationDeleteID, label: L10n.delete) != nil
        }
        let confirmDelete = try XCTUnwrap(confirmationButton(identifier: confirmationDeleteID, label: L10n.delete))
        XCTAssertTrue(confirmDelete.accessibilityActivate())

        await waitUntil("the Downloaded category refreshes after deletion") {
            page.view.renderedLabels.contains(kept.title)
                && !page.view.renderedLabels.contains(removedOne.title)
                && !page.view.renderedLabels.contains(removedTwo.title)
        }
        let expectedNotice = "2 files removed · \(DownloadStorageUsage.formatted(expectedFreedBytes)) freed"
        await waitUntil("the inline notice reports deleted files and storage reclaimed") {
            page.view.renderedIdentifiers.contains("library.category.storageReclaimed")
                && page.view.renderedLabels.contains { $0.contains(expectedNotice) }
        }
        XCTAssertEqual(Set(library.records.keys), Set([kept.videoId]), "only the selected local copies are deleted")
        XCTAssertEqual(Set(library.saved.keys), Set([kept.videoId]))
        XCTAssertEqual(store.library.value?.likedSongs.map(\.videoId), [remoteLiked.videoId])
        XCTAssertEqual(store.library.value?.librarySongs.map(\.videoId), [remoteLibrary.videoId])
        XCTAssertEqual(model.likeState.status(for: remoteLiked.videoId), .like)
        XCTAssertTrue(service.libraryTokens.isEmpty, "local deletion does not change remote library state")
    }

    func testAddSelectedLibrarySongsOpensPickerInLibraryOrderAndCancelKeepsSelection() async throws {
        await enableAccessibilityTree()
        let first = CollectionsFixtures.song("picker-first", "Picker First")
        let second = CollectionsFixtures.song("picker-second", "Picker Second")
        let third = CollectionsFixtures.song("picker-third", "Picker Third")
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [first, second], librarySongs: [third], shelves: [])
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        let page = await host(LibraryCategoryScreen(category: .songs), model: model, inScene: true, settle: 0.8)
        await waitUntil("the Library Songs rows are visible") {
            page.view.renderedLabels.contains { $0.contains(third.title) }
        }

        let selectFound = await page.view.control(identifier: "library.category.select", label: "Select Songs")
        let selectButton = try XCTUnwrap(selectFound, "the selection control is missing: \(page.view.renderedLabels)")
        XCTAssertTrue(selectButton.accessibilityActivate())
        for song in [third, first] {
            let row = try XCTUnwrap(page.view.element(labelContaining: song.title), "missing \(song.title): \(page.view.renderedLabels)")
            XCTAssertTrue(row.accessibilityActivate())
        }
        await waitUntil("both Library songs are selected") { page.view.renderedLabels.contains("2 \(L10n.selected)") }

        let addFound = await page.view.control(identifier: "library.category.selectionAddToPlaylist", label: L10n.addToPlaylist)
        let addButton = try XCTUnwrap(addFound, "Add to Playlist is missing: \(page.view.renderedLabels)")
        XCTAssertTrue(addButton.accessibilityActivate())
        XCTAssertEqual(model.router.sheet, .playlistPicker([first, third]), "the picker receives selected tracks in Library order")

        model.router.dismissSheet()
        XCTAssertTrue(page.view.renderedLabels.contains("2 \(L10n.selected)"), "dismissing without choosing a playlist keeps the selection")
    }

    func testSelectedLibrarySongsPlayNextInLibraryOrderAndExitSelection() async throws {
        await enableAccessibilityTree()
        let first = CollectionsFixtures.song("next-first", "Next First")
        let second = CollectionsFixtures.song("next-second", "Next Second")
        let third = CollectionsFixtures.song("next-third", "Next Third")
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [first, second], librarySongs: [third], shelves: [])
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        let harness = PlayerHarness(test: self)
        harness.settings.swipeToPlayNext = true
        let page = await host(LibraryCategoryScreen(category: .songs), model: model, player: harness.player,
                              inScene: true, settle: 0.8)
        let nowPlaying = CollectionsFixtures.song("next-current", "Now Playing")
        harness.player.play([nowPlaying])
        await waitUntil("the current track is ready") { harness.player.currentSong?.videoId == nowPlaying.videoId }
        await waitUntil("the Library Songs rows are visible") { page.view.renderedLabels.contains(third.title) }

        let selectFound = await page.view.control(identifier: "library.category.select", label: "Select Songs")
        let select = try XCTUnwrap(selectFound)
        XCTAssertTrue(select.accessibilityActivate())
        for song in [second, first] {
            let row = try XCTUnwrap(page.view.element(labelContaining: song.title))
            XCTAssertTrue(row.accessibilityActivate())
        }
        await waitUntil("both tracks are selected") { page.view.renderedLabels.contains("2 \(L10n.selected)") }

        let playNextFound = await page.view.control(
            identifier: "library.category.selectionQueuePreferred", label: L10n.playNext
        )
        let playNext = try XCTUnwrap(playNextFound, "the swipe preference should put Play Next first: \(page.view.renderedLabels)")
        XCTAssertTrue(playNext.accessibilityActivate())
        XCTAssertEqual(harness.player.songs.map(\.videoId), [nowPlaying.videoId, first.videoId, second.videoId])
        await waitUntil("Play Next exits selection mode") { page.view.renderedLabels.contains("Select Songs") }
    }

    func testSelectedLibrarySongsUseSwipePreferenceForAddToQueue() async throws {
        await enableAccessibilityTree()
        let first = CollectionsFixtures.song("queue-first", "Queue First")
        let second = CollectionsFixtures.song("queue-second", "Queue Second")
        let third = CollectionsFixtures.song("queue-third", "Queue Third")
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [first, second], librarySongs: [third], shelves: [])
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        let harness = PlayerHarness(test: self)
        harness.settings.swipeToPlayNext = false
        let page = await host(LibraryCategoryScreen(category: .songs), model: model, player: harness.player,
                              inScene: true, settle: 0.8)
        let nowPlaying = CollectionsFixtures.song("queue-current", "Now Playing")
        let alreadyQueued = CollectionsFixtures.song("queue-existing", "Already Queued")
        harness.player.play([nowPlaying])
        await waitUntil("the current track is ready") { harness.player.currentSong?.videoId == nowPlaying.videoId }
        harness.player.addToQueue([alreadyQueued])
        await waitUntil("the existing song is queued") { harness.player.sections.user.count == 1 }
        await waitUntil("the Library Songs rows are visible") { page.view.renderedLabels.contains(third.title) }

        let selectFound = await page.view.control(identifier: "library.category.select", label: "Select Songs")
        let select = try XCTUnwrap(selectFound)
        XCTAssertTrue(select.accessibilityActivate())
        for song in [second, first] {
            let row = try XCTUnwrap(page.view.element(labelContaining: song.title))
            XCTAssertTrue(row.accessibilityActivate())
        }
        await waitUntil("both tracks are selected") { page.view.renderedLabels.contains("2 \(L10n.selected)") }

        let addToQueueFound = await page.view.control(
            identifier: "library.category.selectionQueuePreferred", label: L10n.addToQueue
        )
        let addToQueue = try XCTUnwrap(addToQueueFound, "the swipe preference should put Add to Queue first: \(page.view.renderedLabels)")
        XCTAssertTrue(addToQueue.accessibilityActivate())
        XCTAssertEqual(harness.player.songs.map(\.videoId), [nowPlaying.videoId, alreadyQueued.videoId, first.videoId, second.videoId])
        await waitUntil("Add to Queue exits selection mode") { page.view.renderedLabels.contains("Select Songs") }
    }

    /// Playlist creation stays available from the overview even when the account has no saved playlists.
    func testSignedInPlaylistCreationAndSpotifyImportRemainAvailable() async throws {
        await enableAccessibilityTree()
        let service = FakeCollectionsService()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [
            HomeShelf(title: "Albums", items: [CollectionsFixtures.card("MPREb_first", "First album")]),
        ])
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        let host = await host(LibraryScreen(), model: model, inScene: true, settle: 0.8)
        let labels = host.view.renderedLabels
        XCTAssertTrue(labels.contains { $0.contains(L10n.newPlaylist) }, "\(labels)")
        XCTAssertTrue(labels.contains { $0.contains(L10n.importSpotify) }, "\(labels)")
        XCTAssertTrue(labels.contains { $0.contains(L10n.albums) }, "\(labels)")
        XCTAssertFalse(labels.contains { $0.contains("First album") }, "the category overview does not inline collection entries")
    }
}

@MainActor
final class LikesAndDislikesTests: XCTestCase {
    /// PORTING.md "Likes and dislikes": clearing the heart takes the song out of Liked Music at
    /// once — the library's list and the open Liked Music page — and out of the library too, since
    /// liking and saving are two flags on YouTube's side.
    func testUnlikingDropsTheSongFromLikedMusicAndTheLibrary() async {
        let (store, service) = makeCollectionsStore()
        let song = CollectionsFixtures.song("liked1", "Liked")
        service.libraryPage = LibraryPage(likedSongs: [song], librarySongs: [], shelves: [HomeShelf(title: "Playlists", items: [])])
        service.songPages[YTMusicRepository.likedMusicBrowseId] = .init(songs: [song, CollectionsFixtures.song("liked2", "Other")], continuation: nil)
        service.menus["liked1"] = SongMenu(likeStatus: .like, inLibrary: true, addToLibraryToken: "add", removeFromLibraryToken: "remove-token")
        await store.loadLibrary()
        await store.openPage(YTMusicRepository.likedMusicBrowseId, seed: nil, type: .playlist)

        await store.ratingChanged("liked1", from: .like, to: .indifferent)
        XCTAssertEqual(store.library.value?.likedSongs.count, 0)
        XCTAssertEqual(store.page(YTMusicRepository.likedMusicBrowseId)?.songs.value?.map(\.videoId), ["liked2"])
        XCTAssertEqual(service.libraryTokens, ["remove-token"])
        XCTAssertTrue(store.libraryStale)
    }

    /// Disliking a song also drops it from Liked Music, but doesn't touch the library save.
    func testDislikingDropsFromLikedMusicOnly() async {
        let (store, service) = makeCollectionsStore()
        let song = CollectionsFixtures.song("liked1", "Liked")
        service.libraryPage = LibraryPage(likedSongs: [song], librarySongs: [], shelves: [HomeShelf(title: "Playlists", items: [])])
        await store.loadLibrary()
        await store.ratingChanged("liked1", from: .like, to: .dislike)
        XCTAssertEqual(store.library.value?.likedSongs.count, 0)
        XCTAssertTrue(service.libraryTokens.isEmpty)
    }

    /// The menu's lookup states a rating the library couldn't know (a dislike); it is remembered.
    /// A watch queue's silence is not read as "not liked".
    func testTheSongMenuRemembersAStatedRatingButNotSilence() async {
        let (store, service) = makeCollectionsStore()
        service.menus["d"] = SongMenu(likeStatus: .dislike, inLibrary: false, addToLibraryToken: nil, removeFromLibraryToken: nil)
        await store.loadSongMenu("d")
        XCTAssertEqual(store.likeState.status(for: "d"), .dislike)

        store.likeState.set(.like, for: "l")
        service.menus["l"] = SongMenu(likeStatus: nil, inLibrary: true, addToLibraryToken: nil, removeFromLibraryToken: nil)
        await store.loadSongMenu("l")
        XCTAssertEqual(store.likeState.status(for: "l"), .like)
    }

    /// Disliking the playing song skips it (the player's rule, reached from the song menu).
    func testDislikingThePlayingSongFromTheMenuSkipsIt() async throws {
        let harness = PlayerHarness(test: self)
        let songs = try ["x1", "x2"].map { try harness.song($0) }
        harness.player.play(songs, startAt: 0)
        await waitUntil("first song current") { harness.player.currentSong?.videoId == "x1" }
        harness.player.toggleDislike(songs[0])
        await waitUntil("skipped to the next") { harness.player.currentSong?.videoId == "x2" }
        XCTAssertEqual(harness.player.likeStatus(of: songs[0]), .dislike)
    }
}

@MainActor
final class PlaylistManagementTests: XCTestCase {
    /// PORTING.md "Playlist management" done criterion: create a playlist, add two songs, rename it;
    /// each step shows on the library card, the picker and the open page.
    func testCreatingAddingTwoSongsAndRenamingShowsEverywhere() async throws {
        let (store, service) = makeCollectionsStore()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [], shelves: [HomeShelf(title: "Albums", items: [CollectionsFixtures.card("MPREb_1", "A")])])
        await store.loadLibrary()

        let first = CollectionsFixtures.song("n1", "First")
        await store.createPlaylist(title: " Road trip ", privacy: .unlisted, songs: [first])
        XCTAssertEqual(service.createdPlaylists.first?.title, "Road trip")
        XCTAssertEqual(service.createdPlaylists.first?.privacy, .unlisted)
        XCTAssertEqual(service.createdPlaylists.first?.videoIds, ["n1"])
        let created = try XCTUnwrap(store.playlists.first)
        XCTAssertEqual(created.browseId, "VLPLnew1")
        XCTAssertNotNil(store.editablePlaylist(created.browseId), "the creator owns it at once")
        // A first playlist: the shelf appears, leading the page.
        XCTAssertEqual(store.library.value?.shelves.first?.title, YTMusicRepository.playlistsShelfTitle)
        XCTAssertEqual(store.library.value?.shelves.first?.items.first?.browseId, "VLPLnew1")

        // Open it, then add two songs (the first is already there and isn't sent again).
        service.songPages["VLPLnew1"] = .init(songs: [first], continuation: nil, owned: true)
        await store.openPage("VLPLnew1", seed: nil, type: .playlist)
        let already = await store.addToPlaylist(created, songs: [first])
        XCTAssertEqual(already, true)
        let result = await store.addToPlaylist(created, songs: [CollectionsFixtures.song("n2", "Second"), CollectionsFixtures.song("n3", "Third")])
        XCTAssertEqual(result, false)
        XCTAssertEqual(service.added.last?.videoIds, ["n2", "n3"])
        XCTAssertEqual(store.page("VLPLnew1")?.songs.value?.map(\.videoId), ["n1", "n2", "n3"])
        XCTAssertEqual(store.page("VLPLnew1")?.songs.value?.last?.setVideoId, "set-n3", "a new row can be removed at once")

        await store.renamePlaylist(created, to: "Summer")
        XCTAssertEqual(service.renamed.last?.title, "Summer")
        XCTAssertEqual(store.playlists.first?.title, "Summer")
        XCTAssertEqual(store.library.value?.shelves.first?.items.first?.title, "Summer")
        XCTAssertEqual(store.page("VLPLnew1")?.title, "Summer")
    }

    /// MainViewModel's `createPlaylistWithVideoIds`: the first 50 ids go with the create, the rest
    /// follow 50 at a time.
    func testCreatingWith120SongsSendsThemInBatchesOf50() async throws {
        let (store, service) = makeCollectionsStore()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [],
                                          shelves: [HomeShelf(title: "Playlists", items: [CollectionsFixtures.card("VLPLold", "Old")])])
        await store.loadLibrary()
        let songs = (1...120).map { CollectionsFixtures.song("b\($0)", "Song \($0)") }

        let created = await store.createPlaylist(title: "Imported", privacy: .private, songs: songs)

        XCTAssertEqual(service.createdPlaylists.map { $0.videoIds.count }, [50])
        XCTAssertEqual(service.createdPlaylists.first?.videoIds, songs.prefix(50).map(\.videoId))
        XCTAssertEqual(service.added.map { $0.playlistId }, ["PLnew1", "PLnew1"])
        XCTAssertEqual(service.added.map { $0.videoIds }, [songs[50..<100].map(\.videoId), songs[100...].map(\.videoId)])
        XCTAssertEqual(created?.browseId, "VLPLnew1")
        let shelf = try XCTUnwrap(store.library.value?.shelves.first { $0.title == "Playlists" })
        XCTAssertEqual(shelf.items.map(\.browseId), ["VLPLnew1", "VLPLold"])
    }

    func testARefusedCreateReturnsNilAndLeavesTheShelf() async throws {
        let (store, service) = makeCollectionsStore()
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [],
                                          shelves: [HomeShelf(title: "Playlists", items: [CollectionsFixtures.card("VLPLold", "Old")])])
        await store.loadLibrary()
        service.failWrites = true

        let created = await store.createPlaylist(title: "Imported", privacy: .private, songs: [CollectionsFixtures.song("b1", "One")])

        XCTAssertNil(created)
        XCTAssertTrue(store.playlists.isEmpty)
        XCTAssertEqual(store.library.value?.shelves.first { $0.title == "Playlists" }?.items.map(\.browseId), ["VLPLold"])
    }

    /// Removing a row takes it off the page at once; deleting a playlist takes its card, its picker
    /// row and its page away.
    func testRemovingASongAndDeletingAPlaylist() async throws {
        var closed: [String] = []
        let (store, service) = makeCollectionsStore()
        store.closePages = { closed.append($0) }
        let mine = UserPlaylist(playlistId: "PLmine", title: "Mine", subtitle: "", thumbnailUrl: nil)
        service.playlists = [mine]
        service.owned["VLPLmine"] = true
        service.libraryPage = LibraryPage(likedSongs: [], librarySongs: [],
                                          shelves: [HomeShelf(title: "Playlists", items: [CollectionsFixtures.card("VLPLmine", "Mine")])])
        service.songPages[CollectionsFixtures.playlistId] = .init(songs: CollectionsFixtures.playlistSongs, continuation: nil, owned: true)
        await store.loadLibrary()
        await store.loadPlaylists()
        await store.openPage(CollectionsFixtures.playlistId, seed: nil, type: .playlist)
        XCTAssertNotNil(store.editablePlaylist(CollectionsFixtures.playlistId))

        await store.removeFromPlaylist(CollectionsFixtures.playlistId, song: CollectionsFixtures.playlistSongs[1])
        XCTAssertEqual(service.removed.first?.entries, [PlaylistEntryRef(setVideoId: "s2", videoId: "p2")])
        XCTAssertEqual(store.page(CollectionsFixtures.playlistId)?.songs.value?.map(\.videoId), ["p1", "p3"])

        await store.deletePlaylist(mine)
        XCTAssertEqual(service.deleted, ["PLmine"])
        XCTAssertTrue(store.playlists.isEmpty)
        XCTAssertNil(store.library.value?.shelves.first { $0.title == "Playlists" }, "an emptied shelf goes; the create tile stays")
        XCTAssertNil(store.page(CollectionsFixtures.playlistId))
        XCTAssertEqual(closed, [CollectionsFixtures.playlistId])
    }

    /// Adding a suggestion moves it from Suggested into the track list.
    func testAddingASuggestedSongMovesItIntoThePlaylist() async {
        let (store, service) = makeCollectionsStore()
        let suggestion = CollectionsFixtures.song("sg", "Suggested")
        service.songPages[CollectionsFixtures.playlistId] = .init(songs: CollectionsFixtures.playlistSongs, continuation: nil, suggested: [suggestion])
        await store.openPage(CollectionsFixtures.playlistId, seed: nil, type: .playlist)
        await store.addSuggestedSong(CollectionsFixtures.playlistId, song: suggestion)
        XCTAssertEqual(service.added.first?.playlistId, "PLmine")
        XCTAssertTrue(store.page(CollectionsFixtures.playlistId)?.suggestedSongs.isEmpty ?? false)
        XCTAssertEqual(store.page(CollectionsFixtures.playlistId)?.songs.value?.last?.videoId, "sg")
    }

    /// Only a playlist confirmed as the account's own is editable; a saved stranger's is not.
    func testOnlyTheAccountsOwnPlaylistsAreEditable() async {
        let (store, service) = makeCollectionsStore()
        service.playlists = [UserPlaylist(playlistId: "PLtheirs", title: "Theirs", subtitle: "", thumbnailUrl: nil)]
        service.owned["VLPLtheirs"] = false
        await store.loadPlaylists()
        XCTAssertNil(store.editablePlaylist("VLPLtheirs"), "unknown is not yes")
        await store.resolvePlaylistOwnership("VLPLtheirs")
        XCTAssertNil(store.editablePlaylist("VLPLtheirs"))
        XCTAssertEqual(store.playlistOwned["VLPLtheirs"], false)
        await store.resolvePlaylistOwnership("VLPLnotInLibrary")
        XCTAssertFalse(service.calls.contains("owned:VLPLnotInLibrary"))
    }

    /// The playlists and who made them belong to the listener they were fetched for: after a switch,
    /// the last listener's playlist is neither editable nor listed, and its ownership is asked again.
    func testAnotherListenersPlaylistsAreNotEditableAfterASwitch() async {
        let (store, service) = makeCollectionsStore()
        service.playlists = [UserPlaylist(playlistId: "PLmine", title: "Mine", subtitle: "", thumbnailUrl: nil)]
        service.owned["VLPLmine"] = true
        await store.loadPlaylists()
        await store.resolvePlaylistOwnership("VLPLmine")
        XCTAssertNotNil(store.editablePlaylist("VLPLmine"))

        service.listenerKey = "listener-2"
        XCTAssertNil(store.editablePlaylist("VLPLmine"), "listener 1's verdict is not listener 2's")
        service.playlists = [UserPlaylist(playlistId: "PLtheirs", title: "Theirs", subtitle: "", thumbnailUrl: nil)]
        await store.loadPlaylistsIfNeeded()
        XCTAssertEqual(store.playlists.map(\.playlistId), ["PLtheirs"], "listener 1's list is not kept as listener 2's")

        service.playlists.append(UserPlaylist(playlistId: "PLmine", title: "Mine", subtitle: "", thumbnailUrl: nil))
        service.owned["VLPLmine"] = false
        await store.loadPlaylists()
        await store.resolvePlaylistOwnership("VLPLmine")
        XCTAssertEqual(service.calls.filter { $0 == "owned:VLPLmine" }.count, 2, "asked again for the new listener")
        XCTAssertNil(store.editablePlaylist("VLPLmine"))
    }

    /// A → B → A while A's first load is still out: that older answer must not replace the newer
    /// load's playlists once it finally arrives.
    func testAnOlderPlaylistLoadDoesNotOverwriteANewerOneAfterSwitchingBack() async {
        let (store, service) = makeCollectionsStore()
        func playlist(_ id: String) -> UserPlaylist { UserPlaylist(playlistId: id, title: id, subtitle: "", thumbnailUrl: nil) }

        service.playlists = [playlist("PLold")]
        service.holdNextPlaylists = true
        let entered = expectation(description: "A's first load is out")
        service.playlistsEntered = entered
        let first = Task { await store.loadPlaylists() }
        await fulfillment(of: [entered], timeout: 5)
        defer { service.releasePlaylists() }

        service.listenerKey = "listener-2"
        service.playlists = [playlist("PLb")]
        await store.loadPlaylists()
        service.listenerKey = "listener-1"
        service.playlists = [playlist("PLnew")]
        await store.loadPlaylists()
        XCTAssertEqual(store.playlists.map(\.playlistId), ["PLnew"])

        service.releasePlaylists()
        await first.value
        XCTAssertEqual(store.playlists.map(\.playlistId), ["PLnew"], "the older load's answer is dropped")
    }

    /// Pinning is on the device only, in pin order, and refused past five rather than evicting.
    func testPinningIsCappedAtFive() {
        let settings = makeTestSettings()
        for index in 1...5 { XCTAssertTrue(settings.togglePinnedPlaylist("VL\(index)")) }
        XCTAssertFalse(settings.togglePinnedPlaylist("VL6"))
        XCTAssertEqual(settings.pinnedPlaylists, ["VL1", "VL2", "VL3", "VL4", "VL5"])
        XCTAssertFalse(settings.togglePinnedPlaylist("VL1"))
        XCTAssertEqual(settings.pinnedPlaylists.first, "VL2")
    }

    func testThePickerRendersTheListAndTheForm() async {
        let service = FakeCollectionsService()
        service.playlists = [UserPlaylist(playlistId: "PL1", title: "One", subtitle: "3 songs", thumbnailUrl: nil)]
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        let picker = await host(PlaylistPickerSheet(songs: [CollectionsFixtures.song("x", "X")]), model: model, inNavigation: false)
        XCTAssertEqual(store.playlists.count, 1)
        XCTAssertGreaterThan(picker.view.bounds.height, 0)
        let form = await self.host(PlaylistPickerSheet(songs: []), model: model, colorScheme: .light, inNavigation: false)
        XCTAssertGreaterThan(form.view.bounds.height, 0)
    }
}

@MainActor
final class MultiPlaylistAddTests: XCTestCase {
    private func playlist(_ id: String, _ title: String) -> UserPlaylist {
        UserPlaylist(playlistId: id, title: title, subtitle: "", thumbnailUrl: nil)
    }

    /// PORTING.md "Playlist management" done criterion: one tap adds a song to every ticked
    /// playlist. Three ticked rows — one already has it, one refuses — go out one at a time, in the
    /// picker's order, and the duplicate is never sent.
    func testABatchAddsToEachTickedPlaylistInOrderSkippingADuplicate() async throws {
        let service = FakeCollectionsService()
        let (store, _) = makeCollectionsStore(service)
        let song = CollectionsFixtures.song("x", "X")
        let hasIt = playlist("PLhas", "Has it")
        let open = playlist("PLopen", "Open")
        let refuses = playlist("PLrefuses", "Refuses")
        service.allSongsById[hasIt.browseId] = [song]
        service.addFailures = [refuses.playlistId]

        let summary = await store.addToPlaylists([hasIt, open, refuses], songs: [song])
        let result = try XCTUnwrap(summary)

        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.alreadyThere, 1)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(service.calls.filter { $0.hasPrefix("add:") }, ["add:PLopen", "add:PLrefuses"],
                       "in the order they were ticked, and the playlist that already has the song is never sent")
        XCTAssertEqual(service.added.map { $0.playlistId }, ["PLopen"])
    }

    /// The batch leaves one notice, naming the outcome that matters most: what went in, else that
    /// it was all there already, else that it didn't work (MainActivity's `onAdd`).
    func testTheBatchNoticeSaysWhatHappenedToTheMostPlaylists() {
        XCTAssertEqual(PlaylistBatchNotice.text(added: 2, alreadyThere: 0, failed: 1), "Added to 2 playlists")
        XCTAssertEqual(PlaylistBatchNotice.text(added: 1, alreadyThere: 1, failed: 1), "Added to playlist")
        XCTAssertEqual(PlaylistBatchNotice.text(added: 0, alreadyThere: 2, failed: 0), "Already in playlist")
        XCTAssertEqual(PlaylistBatchNotice.text(added: 0, alreadyThere: 1, failed: 1), "Failed")
        XCTAssertEqual(PlaylistBatchNotice.text(added: 0, alreadyThere: 0, failed: 3), "Failed")
    }

    /// The sheet's button counts the ticks and stays off until there is one; the ticks are the
    /// rows' ids, so a refreshed list keeps them.
    func testThePickerButtonCountsTheTicksAndIsOffUntilOneIsTicked() {
        var selection = PlaylistPickerSelection()
        XCTAssertEqual(selection.buttonTitle, "Add to playlist")
        XCTAssertTrue(selection.isEmpty, "nothing ticked: the button is disabled")

        selection.toggle("PL1")
        selection.toggle("PL2")
        XCTAssertEqual(selection.buttonTitle, "Add to 2 playlists")
        XCTAssertFalse(selection.isEmpty)
        XCTAssertEqual(selection.picked(from: [playlist("PL2", "Two"), playlist("PL1", "One")]).map(\.playlistId),
                       ["PL2", "PL1"], "the list's order, not the ticks'")

        selection.toggle("PL1")
        XCTAssertEqual(selection.buttonTitle, "Add to 1 playlist")
        selection.toggle("PL2")
        XCTAssertEqual(selection.buttonTitle, "Add to playlist")
        XCTAssertTrue(selection.isEmpty)
    }

    /// A row toggles its tick in place: the sheet stays up, and only the button closes it.
    func testTappingAPlaylistRowTicksItWithoutClosingTheSheet() async throws {
        await enableAccessibilityTree()
        let service = FakeCollectionsService()
        service.playlists = [playlist("PL1", "One"), playlist("PL2", "Two")]
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        let songs = [CollectionsFixtures.song("x", "X")]
        model.router.present(.playlistPicker(songs))
        let host = await host(PlaylistPickerSheet(songs: songs), model: model, inNavigation: false,
                              inScene: true, settle: 0.8)
        let screen = { host.view.renderedLabels }

        let buttonControl = await host.view.control(identifier: "picker.add", label: "Add to playlist")
        let button = try XCTUnwrap(buttonControl, "the button is not on screen: \(screen())")
        XCTAssertTrue(button.accessibilityTraits.contains(.notEnabled), "nothing is ticked: the button is off")

        let rowControl = await host.view.control(identifier: "picker.playlist", label: "One")
        let row = try XCTUnwrap(rowControl, "the row is not on screen: \(screen())")
        XCTAssertTrue(row.accessibilityActivate(), "the row took no tap")
        let tickedControl = await host.view.control(identifier: "picker.playlist", label: "One")
        let ticked = try XCTUnwrap(tickedControl, "the row left the screen: \(screen())")
        XCTAssertTrue(ticked.accessibilityTraits.contains(.selected), "the row shows its tick: \(screen())")
        XCTAssertNotNil(model.router.sheet, "a tick is not a choice: the sheet has to stay up")

        let countedControl = await host.view.control(identifier: "picker.add", label: "Add to 1 playlist")
        let add = try XCTUnwrap(countedControl, "the button does not count the tick: \(screen())")
        XCTAssertFalse(add.accessibilityTraits.contains(.notEnabled), "one is ticked: the button is on")
        XCTAssertTrue(add.accessibilityActivate(), "the button took no tap")
        await waitUntil("the button closes the sheet") { model.router.sheet == nil }
        XCTAssertNil(model.router.sheet, "the button is what closes the sheet")
    }
}

private extension UIView {
    /// The controls under this view that speak `label` and carry `identifier` — what a tap from a
    /// VoiceOver user lands on, never a plain view — then those that only speak the one or only
    /// carry the other. The sheet's heading reads "Add to playlist" too, so a match is a button.
    func accessibleControls(identifier: String, label: String) -> [NSObject] {
        var both: [NSObject] = []
        var named: [NSObject] = []
        var identified: [NSObject] = []
        func walk(_ element: Any) {
            if let object = element as? NSObject {
                let isButton = object.accessibilityTraits.contains(.button)
                if !(object is UIView) {
                    let name = object.accessibilityLabel
                    let id = (object as? UIAccessibilityIdentification)?.accessibilityIdentifier
                    let speaks = name == label || name?.hasPrefix(label + ",") == true
                    if isButton && speaks && id == identifier {
                        both.append(object)
                    } else if isButton && speaks {
                        named.append(object)
                    } else if id == identifier {
                        identified.append(object)
                    }
                }
                for child in object.accessibilityElements ?? [] { walk(child) }
            }
            if let view = element as? UIView {
                for child in view.subviews { walk(child) }
            }
        }
        walk(self)
        return both + named + identified
    }

    /// The first accessibility element whose label contains `text`, for a row that is tapped
    /// rather than a button.
    func element(labelContaining text: String) -> NSObject? {
        func walk(_ element: Any) -> NSObject? {
            if let object = element as? NSObject {
                if !(object is UIView), let label = object.accessibilityLabel, label.contains(text) { return object }
                for child in object.accessibilityElements ?? [] { if let found = walk(child) { return found } }
            }
            if let view = element as? UIView {
                for child in view.subviews { if let found = walk(child) { return found } }
            }
            return nil
        }
        return walk(self)
    }

    /// Waits for SwiftUI's accessibility tree — it builds it after the first layout, and rebuilds
    /// it after a state change — then returns the first control for `identifier`/`label`.
    func control(identifier: String, label: String, timeout: TimeInterval = 5) async -> NSObject? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let found = accessibleControls(identifier: identifier, label: label).first { return found }
            try? await Task.sleep(for: .milliseconds(50))
        } while Date() < deadline
        return nil
    }
}

@MainActor
final class HistoryTests: XCTestCase {
    /// PORTING.md "History": the account's history, most recent first; tapping a row plays from
    /// that point with the rest of the history behind it.
    func testTheHistoryLoadsAndTappingARowPlaysFromThere() async throws {
        await enableAccessibilityTree()
        let service = FakeCollectionsService()
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        let harness = PlayerHarness(test: self)
        // The service hands back the account's order, newest first; the screen shows it as it comes.
        service.historySongs = try ["h3", "h2", "h1"].map { try harness.song($0) }
        let host = await host(HistoryScreen(), model: model, player: harness.player, inScene: true, settle: 0.8)
        let songs = try XCTUnwrap(store.history.value)
        XCTAssertEqual(songs.map(\.videoId), ["h3", "h2", "h1"])

        // The second row, tapped the way a VoiceOver user taps it.
        let title = songs[1].title
        await waitUntil("the history rows are on screen") { host.view.renderedLabels.contains { $0.contains(title) } }
        let row = try XCTUnwrap(host.view.element(labelContaining: title), "no row for \(title): \(host.view.renderedLabels)")
        XCTAssertTrue(row.accessibilityActivate(), "the row took no tap")
        XCTAssertEqual(harness.player.currentSong?.videoId, "h2")
        XCTAssertEqual(harness.player.songs.map(\.videoId), ["h3", "h2", "h1"], "the rest of the history is behind it")
        XCTAssertEqual(harness.player.playingFromSource?.type, .history)
    }

    func testSignedOutOrEmptyHistorySaysSo() async {
        let service = FakeCollectionsService()
        service.isSignedIn = false
        let (store, _) = makeCollectionsStore(service)
        await store.loadHistory()
        XCTAssertEqual(store.history.errorMessage, L10n.historySignInRequired)
        service.isSignedIn = true
        await store.loadHistory()
        XCTAssertEqual(store.history.errorMessage, L10n.historyEmpty)
    }

    func testTheHistoryRenders() async {
        let service = FakeCollectionsService()
        service.historySongs = [CollectionsFixtures.song("h1", "One")]
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        let host = await host(HistoryScreen(), model: model)
        XCTAssertEqual(store.history.value?.count, 1)
        XCTAssertGreaterThan(host.view.bounds.height, 0)
    }
}

@MainActor
final class SongActionsMenuTests: XCTestCase {
    /// PORTING.md "Song actions menu" done criterion: every row works on a song from Search. Each
    /// row is tapped the way a VoiceOver user taps it, and its action reaches the player, the
    /// queue, the downloads or the pages.
    func testEveryRowWorksOnASongFromSearch() async throws {
        await enableAccessibilityTree()
        let service = FakeCollectionsService()
        var song = CollectionsFixtures.song("search1", "Instant Crush")
        song.albumId = "MPREb_ram"
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        var enqueued: [[Song]] = []
        store.enqueueDownloads = { songs, _ in enqueued.append(songs) }

        let host = await host(SongActionsSheet(song: song), model: model, inNavigation: false, inScene: true, settle: 0.8)
        XCTAssertTrue(service.calls.contains("menu:search1"), "the menu refreshes the rating as it opens")
        func tap(_ identifier: String, _ label: String) async throws {
            let found = await host.view.control(identifier: identifier, label: label)
            let row = try XCTUnwrap(found, "the \(label) row is not on screen: \(host.view.renderedLabels)")
            XCTAssertTrue(row.accessibilityActivate(), "the \(label) row took no tap")
        }

        // Like: the player's rating, which the sheet shows in place.
        try await tap("songActions.like", L10n.like)
        await waitUntil("the song is liked") { model.player.likeStatus(of: song) == .like }
        // Download.
        try await tap("songActions.download", L10n.download)
        XCTAssertEqual(enqueued.first?.map(\.videoId), ["search1"])
        // Play next / add to queue go through the player's queue.
        try await tap("songActions.playNext", L10n.playNext)
        XCTAssertEqual(model.player.notice?.message, L10n.songWillPlayNext)
        try await tap("songActions.addToQueue", L10n.addToQueue)
        XCTAssertEqual(model.player.notice?.message, L10n.songAddedToQueue)
        // Open album / artist route to their pages.
        try await tap("songActions.openAlbum", L10n.openAlbum)
        try await tap("songActions.openArtist", L10n.openArtist)
        XCTAssertEqual(model.router.path(for: model.router.selectedTab).map(\.browseId), ["MPREb_ram", "UCartist"])
        // Share builds the track's link; the row is a ShareLink, which a test cannot tap.
        XCTAssertEqual(DetailText.shareURL(videoId: song.videoId)?.absoluteString, "https://music.youtube.com/watch?v=search1")
    }

    /// "Remove from this playlist" appears only on an editable playlist page for a row with an
    /// entry id — checked through the sheet's own rule.
    func testRemoveFromPlaylistIsOfferedOnlyOnTheAccountsOwnPlaylist() async {
        let service = FakeCollectionsService()
        service.playlists = [UserPlaylist(playlistId: "PLmine", title: "Mine", subtitle: "", thumbnailUrl: nil)]
        service.owned["VLPLmine"] = true
        let (_, store, _) = makeCollectionsTestModel(self, service: service)
        await store.loadPlaylists()
        await store.resolvePlaylistOwnership("VLPLmine")
        XCTAssertNotNil(store.editablePlaylist("VLPLmine"))
        XCTAssertNil(store.editablePlaylist("VLPLother"))
    }

    /// On a playlist kept on this device, "Remove from this playlist" is offered signed out, where
    /// the account rows are not, and never from the player (MainActivity's local-page removal).
    func testRemoveIsOfferedOnADevicePlaylistSignedOutButNotFromThePlayer() async throws {
        await enableAccessibilityTree()
        let service = FakeCollectionsService()
        service.isSignedIn = false
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        let harness = PlayerHarness(test: self)
        harness.player.play([try harness.playerSong("dev1")])
        await waitUntil("a song is current") { harness.player.currentSong != nil }
        let song = try XCTUnwrap(harness.player.currentSong)
        let saved = store.saveDevicePlaylist(title: "Road Trip", songs: [song])
        model.router.open(.playlist(browseId: saved.browseId, seed: nil))

        let fromPage = await host(SongActionsSheet(song: song), model: model, player: harness.player, inNavigation: false,
                                  inScene: true, settle: 0.8)
        let remove = await fromPage.view.control(identifier: "songActions.removeFromPlaylist", label: L10n.removeFromPlaylist)
        XCTAssertNotNil(remove, "\(fromPage.view.renderedLabels)")
        XCTAssertTrue(fromPage.view.accessibleControls(identifier: "songActions.like", label: L10n.like).isEmpty,
                      "signed out has no Like: \(fromPage.view.renderedLabels)")

        model.router.nowPlaying.open()
        let fromPlayer = await host(SongActionsSheet(song: song), model: model, player: harness.player, inNavigation: false,
                                    inScene: true, settle: 0.8)
        let drawn = await fromPlayer.view.control(identifier: "songActions.playNext", label: L10n.playNext)
        XCTAssertNotNil(drawn, "the menu drew its rows: \(fromPlayer.view.renderedLabels)")
        XCTAssertTrue(fromPlayer.view.accessibleControls(identifier: "songActions.removeFromPlaylist", label: L10n.removeFromPlaylist).isEmpty,
                      "\(fromPlayer.view.renderedLabels)")
    }

    /// The sleep timer picker's rows arm and cancel the timer.
    func testTheSleepTimerPickerArmsAndCancels() async throws {
        await enableAccessibilityTree()
        let (model, _, _) = makeCollectionsTestModel(self)
        let host = await host(SleepTimerPicker(accent: .red, divider: .gray) {}, model: model, inNavigation: false,
                              inScene: true, settle: 0.8)
        func tap(_ identifier: String, _ label: String) async throws {
            let found = await host.view.control(identifier: identifier, label: label)
            let row = try XCTUnwrap(found, "the \(label) row is not on screen: \(host.view.renderedLabels)")
            XCTAssertTrue(row.accessibilityActivate(), "the \(label) row took no tap")
        }

        try await tap("sleepTimer.afterThisSong", L10n.afterThisSong)
        XCTAssertEqual(model.player.sleepTimer?.afterTrack, true)
        try await tap("sleepTimer.off", L10n.turnOffTimer)
        XCTAssertNil(model.player.sleepTimer)
    }
}

@MainActor
final class BrowseActionsMenuTests: XCTestCase {
    /// PORTING.md "Album and playlist actions menu" done criterion: "Download all" on an album saves
    /// every track — filed under the album, each row stamped with the album's name and cover.
    func testDownloadAllOnAnAlbumCardQueuesEveryTrack() async throws {
        let (store, service) = makeCollectionsStore()
        service.allSongsById["MPREb_card"] = CollectionsFixtures.albumSongs
        var batches: [([Song], DownloadTarget?)] = []
        store.enqueueDownloads = { batches.append(($0, $1)) }
        let card = BrowseItem(browseId: "MPREb_card", title: "Discovery", subtitle: "Daft Punk", thumbnailUrl: "https://x/cover.jpg", type: .album)

        let tracks = try await store.songs(for: card, known: []).get()
        store.downloadAll(tracks, item: card)
        let batch = try XCTUnwrap(batches.first)
        XCTAssertEqual(batch.0.map(\.videoId), CollectionsFixtures.albumSongs.map(\.videoId))
        XCTAssertTrue(batch.0.allSatisfy { $0.albumName == "Discovery" && $0.thumbnailUrl == "https://x/cover.jpg" })
        XCTAssertTrue(batch.0.allSatisfy { $0.playbackSourceType == .browse && $0.playbackSourceId == "MPREb_card" })
        XCTAssertEqual(batch.1?.id, "MPREb_card")
        XCTAssertEqual(batch.1?.playlist, false)
    }

    func testDownloadMissingAlbumTracksPreservesTrackAndReleaseOrder() throws {
        let (store, _) = makeCollectionsStore()
        let album = BrowseItem(
            browseId: "MPREb_missing_tracks", title: "Partial Release", subtitle: "Artist",
            thumbnailUrl: "https://example.com/cover.jpg", type: .album
        )
        let tracks = [
            CollectionsFixtures.song("already-local", "Already Local"),
            CollectionsFixtures.song("missing-first", "Missing First"),
            CollectionsFixtures.song("missing-second", "Missing Second"),
        ]
        let missingTracks = LibraryAlbumDownloadSelection.missingTracks(
            from: tracks, downloadedIDs: [tracks[0].videoId]
        )
        XCTAssertEqual(missingTracks.map(\.videoId), ["missing-first", "missing-second"])
        XCTAssertTrue(LibraryAlbumDownloadSelection.hasMissingTracks(
            tracks.map(\.videoId), downloadedIDs: [tracks[0].videoId]
        ))
        XCTAssertFalse(LibraryAlbumDownloadSelection.hasMissingTracks(
            tracks.map(\.videoId), downloadedIDs: Set(tracks.map(\.videoId))
        ), "the action is unavailable when every album track is downloaded")

        var batches: [([Song], DownloadTarget?)] = []
        store.enqueueDownloads = { batches.append(($0, $1)) }
        store.downloadAll(missingTracks, item: album)
        let batch = try XCTUnwrap(batches.first)
        XCTAssertEqual(batch.0.map(\.videoId), ["missing-first", "missing-second"])
        XCTAssertEqual(batch.1?.id, album.browseId)
        XCTAssertEqual(batch.1?.title, album.title)
        XCTAssertEqual(batch.1?.subtitle, album.subtitle)
        XCTAssertEqual(batch.1?.thumbnailUrl, album.thumbnailUrl)
        XCTAssertEqual(batch.1?.playlist, false)
    }

    /// Queue rows work from a card whose page was never opened (the listing is fetched), and a card
    /// with nothing behind it says so.
    func testQueueRowsFetchTheListingForACard() async throws {
        let (store, service) = makeCollectionsStore()
        service.allSongsById["VLPLcard"] = CollectionsFixtures.playlistSongs
        let card = BrowseItem(browseId: "VLPLcard", title: "Mix", subtitle: "", thumbnailUrl: nil, type: .playlist)
        let songs = try await store.songs(for: card, known: []).get()
        XCTAssertEqual(songs.map(\.videoId), ["p1", "p2", "p3"])
        XCTAssertTrue(songs.allSatisfy { $0.albumName == nil })

        let harness = PlayerHarness(test: self)
        harness.player.addToQueue(songs)
        XCTAssertEqual(harness.player.songs.count, 3)

        let empty = await store.songs(for: BrowseItem(browseId: "VLPLnothing", title: "", subtitle: "", thumbnailUrl: nil, type: .playlist), known: [])
        if case .success = empty { XCTFail("an empty listing is an error") }
    }

    /// The page's own overflow hands the sheet its rows (no Play/Shuffle/Open); a card does not.
    func testTheSheetFromThePageUsesThePagesRows() async throws {
        await enableAccessibilityTree()
        let service = FakeCollectionsService()
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        let harness = PlayerHarness(test: self)
        let item = BrowseItem(browseId: CollectionsFixtures.albumId, title: "Discovery", subtitle: "", thumbnailUrl: nil, type: .album)
        store.pageMenuContext = CollectionsPageMenuContext(
            browseId: CollectionsFixtures.albumId,
            songs: CollectionsFixtures.albumSongs,
            queueSongs: [CollectionsFixtures.albumSongs[2]]
        )
        let page = await host(BrowseActionsSheet(item: item), model: model, player: harness.player,
                              inNavigation: false, inScene: true, settle: 0.8)
        let queueRow = await page.view.control(identifier: "browseActions.playNext", label: L10n.playNext)
        XCTAssertNotNil(queueRow, "the page's sheet drew no rows: \(page.view.renderedLabels)")
        func draws(_ host: UIHostingController<AnyView>, _ identifier: String, _ label: String) -> Bool {
            !host.view.accessibleControls(identifier: identifier, label: label).isEmpty
        }
        let openLabel = DetailText.openLabel(of: .album)
        XCTAssertTrue(draws(page, "browseActions.downloadAll", L10n.downloadAll), "\(page.view.renderedLabels)")
        XCTAssertFalse(draws(page, "browseActions.play", L10n.play), "the page has Play beside the menu already")
        XCTAssertFalse(draws(page, "browseActions.shuffle", L10n.shuffle), "the page has Shuffle beside the menu already")
        XCTAssertFalse(draws(page, "browseActions.open", openLabel), "the page is already open")
        let addToQueue = await page.view.control(identifier: "browseActions.addToQueue", label: L10n.addToQueue)
        XCTAssertTrue(addToQueue?.accessibilityActivate() ?? false, "the queue action took no tap")
        await waitUntil("the page queues only its visible tracks") {
            harness.player.songs.map(\.videoId) == [CollectionsFixtures.albumSongs[2].videoId]
        }

        let cardItem = BrowseItem(browseId: "VLPLx", title: "X", subtitle: "", thumbnailUrl: nil, type: .playlist)
        let card = await self.host(BrowseActionsSheet(item: cardItem), model: model, colorScheme: .light, inNavigation: false,
                                   inScene: true, settle: 0.8)
        let cardQueueRow = await card.view.control(identifier: "browseActions.playNext", label: L10n.playNext)
        XCTAssertNotNil(cardQueueRow, "the card's sheet drew no rows: \(card.view.renderedLabels)")
        XCTAssertTrue(draws(card, "browseActions.play", L10n.play), "\(card.view.renderedLabels)")
        XCTAssertTrue(draws(card, "browseActions.shuffle", L10n.shuffle), "\(card.view.renderedLabels)")
        XCTAssertTrue(draws(card, "browseActions.open", DetailText.openLabel(of: .playlist)), "\(card.view.renderedLabels)")
    }

    /// A playlist kept on this device is the listener's, signed in or out: Rename, Delete playlist
    /// and Download all, but no Share, since it has no YouTube Music page (MainActivity.kt:5391-5418,5493).
    func testADevicePlaylistCanBeRenamedDeletedAndDownloadedButNotShared() async throws {
        await enableAccessibilityTree()
        let service = FakeCollectionsService()
        let (model, store, _) = makeCollectionsTestModel(self, service: service)
        let item = store.saveDevicePlaylist(title: "Road Trip", songs: [CollectionsFixtures.song("r1", "One")]).browseItem
        for signedIn in [false, true] {
            service.isSignedIn = signedIn
            let sheet = await host(BrowseActionsSheet(item: item), model: model, inNavigation: false, inScene: true, settle: 0.8)
            let rename = await sheet.view.control(identifier: "browseActions.rename", label: L10n.rename)
            XCTAssertNotNil(rename, "signed in: \(signedIn), \(sheet.view.renderedLabels)")
            for (identifier, label) in [("browseActions.delete", L10n.deletePlaylist), ("browseActions.downloadAll", L10n.downloadAll)] {
                XCTAssertFalse(sheet.view.accessibleControls(identifier: identifier, label: label).isEmpty,
                               "\(label), signed in: \(signedIn), \(sheet.view.renderedLabels)")
            }
            XCTAssertTrue(sheet.view.accessibleControls(identifier: "browseActions.share", label: L10n.share).isEmpty,
                          "signed in: \(signedIn), \(sheet.view.renderedLabels)")
        }
    }

    func testDownloadedAlbumActionsPinTheirLocalGroupKey() async throws {
        await enableAccessibilityTree()
        let store = DownloadStore(root: makeTemporaryDirectory(self))
        try store.prepare()
        let library = DownloadLibrary(store: store)
        let (model, collections, _) = makeCollectionsTestModel(self, downloadLibrary: library)
        let item = BrowseItem(browseId: "local:group:Mix", title: "Mix", subtitle: "", thumbnailUrl: nil, type: .other)
        collections.pageMenuContext = CollectionsPageMenuContext(
            browseId: item.browseId, songs: CollectionsFixtures.playlistSongs, downloadAlbumKey: "asked:VLPLmix"
        )

        let page = await host(BrowseActionsSheet(item: item), model: model, inNavigation: false, inScene: true, settle: 0.8)
        let pin = await page.view.control(identifier: "browseActions.pinDownloadedAlbum", label: L10n.pin)
        XCTAssertNotNil(pin, "the Downloads group menu omitted Pin: \(page.view.renderedLabels)")
        XCTAssertTrue(pin?.accessibilityActivate() ?? false, "the pin action did not activate")
        XCTAssertTrue(library.pinnedAlbumKeys.contains("asked:VLPLmix"))
    }
}

/// The bar takes the page's title only once the header's own title has scrolled under it
/// (MainActivity's `detailScrolled`), and gives it back on the way up.
@MainActor
final class DetailScrollTitleTests: XCTestCase {
    private func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }

    private func check(_ screen: some View, model: AppModel, title: String) async throws {
        let host = await host(screen, model: model, settle: 1)
        let scroll = try XCTUnwrap(all(host.view).compactMap { $0 as? UIScrollView }.max { $0.contentSize.height < $1.contentSize.height })
        // A root page with no title and nothing in its bar may have no bar drawn at all yet.
        func barTitle() -> String { all(host.view).compactMap { $0 as? UINavigationBar }.first?.topItem?.title ?? "" }
        XCTAssertEqual(barTitle(), "", "the header shows the title at the top of the page")
        scroll.setContentOffset(CGPoint(x: 0, y: 1500), animated: false)
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .seconds(0.6))
        XCTAssertEqual(barTitle(), title)
        scroll.setContentOffset(.zero, animated: false)
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .seconds(0.6))
        XCTAssertEqual(barTitle(), "")
    }

    func testTheAlbumBarTakesTheTitleOnceTheHeaderScrollsAway() async throws {
        let service = FakeCollectionsService()
        var page = CollectionsFixtures.albumPage
        page.songs = (1...40).map { CollectionsFixtures.song("x\($0)", "Song \($0)") }
        service.songPages[CollectionsFixtures.albumId] = page
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        try await check(AlbumPlaylistScreen(browseId: CollectionsFixtures.albumId, seed: nil), model: model, title: "Discovery")
    }

    func testTheArtistBarTakesTheNameOnceTheHeaderScrollsAway() async throws {
        let service = FakeCollectionsService()
        service.artistPages[CollectionsFixtures.artistId] = CollectionsFixtures.artistPage
        let (model, _, _) = makeCollectionsTestModel(self, service: service)
        try await check(ArtistScreen(browseId: CollectionsFixtures.artistId, seed: nil), model: model, title: "Daft Punk")
    }
}


@MainActor
@Observable
private final class DownloadedBadgeTestState {
    let library: DownloadLibrary
    let videoId: String
    var downloadState: DownloadState?

    init(library: DownloadLibrary, videoId: String) {
        self.library = library
        self.videoId = videoId
    }
}

@MainActor
private struct DownloadedBadgeTestView: View {
    let state: DownloadedBadgeTestState

    var body: some View {
        DownloadedBadge(videoId: state.videoId, tint: .green, library: state.library,
                        downloadStateProvider: { state.downloadState })
            .frame(width: 100, height: 40)
    }
}

@MainActor
final class DownloadedBadgeTests: XCTestCase {
    func testBadgeTracksQueuedRunningCompletionAndCancellation() async throws {
        await enableAccessibilityTree()
        let (model, _, _) = makeCollectionsTestModel(self)
        let library = makeTestDownloadLibrary(self)
        let source = try TestAudio.tone(seconds: 1, format: .m4a, in: makeTemporaryDirectory(self), name: "Badge")
        let importer = LocalMusicImporter(library: library)
        let firstImport = await importer.importItems(at: [source])
        let song = try XCTUnwrap(firstImport.imported.first)
        XCTAssertTrue(library.delete(song.videoId))

        let state = DownloadedBadgeTestState(library: library, videoId: song.videoId)
        let host = await host(DownloadedBadgeTestView(state: state), model: model, inNavigation: false, inScene: true)
        XCTAssertFalse(host.view.renderedLabels.contains(L10n.downloaded))

        state.downloadState = .queued
        await waitUntil("the queued marker appears") { host.view.renderedLabels.contains(L10n.queued) }

        state.downloadState = .running(fraction: 0.42)
        await waitUntil("the progress marker replaces the queued marker") {
            host.view.renderedLabels.contains(L10n.downloading) && !host.view.renderedLabels.contains(L10n.queued)
        }

        state.downloadState = .queued
        await waitUntil("the queued marker returns") { host.view.renderedLabels.contains(L10n.queued) }
        state.downloadState = nil
        await waitUntil("cancelling removes transient progress") {
            !host.view.renderedLabels.contains(L10n.queued) && !host.view.renderedLabels.contains(L10n.downloading)
        }

        state.downloadState = .running(fraction: 0.9)
        let completedImport = await importer.importItems(at: [source])
        XCTAssertEqual(completedImport.imported.first?.videoId, song.videoId)
        await waitUntil("the saved check takes priority when download completes") {
            host.view.renderedLabels.contains(L10n.downloaded) && !host.view.renderedLabels.contains(L10n.downloading)
        }
        state.downloadState = nil
        XCTAssertTrue(library.delete(song.videoId))
        await waitUntil("deleting the saved track removes its check") { !host.view.renderedLabels.contains(L10n.downloaded) }
    }
}
