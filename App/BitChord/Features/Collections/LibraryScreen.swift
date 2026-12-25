import BitChordCore
import Downloads
import InnerTube
import PlaybackQueue
import Replay
import SwiftUI

/// The Library tab (ports ui/screens/LibraryScreen.kt, placed the way MainActivity.kt places it).
///
/// Top to bottom, as on Android: the page title; Replay — its headline cards once there is
/// listening to show, a single banner before that; the Spotify link while signed in to Spotify; the On device shelf (Downloads, Local music,
/// WebDAV, SMB, then every playlist downloaded whole, then every one kept on this device); and
/// then, signed out, Playlists (Import Spotify and the playlists kept on this device) above the
/// sign-in prompt — or, signed in, the account's shelves: Playlists (always drawn, with the New playlist and Import Spotify tiles,
/// pinned playlists first — Liked Music is one of its cards), Albums, Artists, Subscriptions… Each
/// row stops at five cards with "Show all" opening the rest as a grid. Holding a card opens its
/// menu; pull to refresh fetches the feed again. The History button, the download manager and the
/// account photo are the shared top bar's (Features/Account).
struct LibraryScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerController.self) private var player
    @State private var favoriteLyrics = FavoriteLyricLinesStore.shared
    @State private var pendingFavorite: FavoriteLyricLine?
    @State private var importingSpotify = false
    @State private var libraryFilter: LibraryFilter = .all
    @State private var query = ""

    private var store: CollectionsStore { CollectionsStore.shared(for: model) }

    var body: some View {
        let store = store
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ReplayEntry(cards: store.replayCards, holder: store.service.accountName,
                            memberSince: store.replayMemberSince) { _ in
                    // Android opens Replay at the tapped card's chart (the banner: the intro). The
                    // shell's route carries no landing page yet — requested change in the
                    // Collections report: `.replay(landing: page)`.
                    model.router.open(.replay)
                }
                if let spotify = LibraryShelves.spotifyLink(settings: settings) {
                    LibraryLinkRow(item: spotify, logo: "SpotifyLogo") { open(spotify) }
                }
                LibraryFilterChips(selection: $libraryFilter)
                Button { model.router.open(.listeningInsights) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "chart.bar.xaxis")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        Text(L10n.listeningInsights).font(.headline)
                        Spacer()
                        Image(systemName: AppSymbol.chevronRight).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, CollectionsMetrics.gutter)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("library.listeningInsights")
                Button { model.router.open(.savedQueues) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        Text(L10n.savedQueues).font(.headline)
                        Spacer()
                        Image(systemName: AppSymbol.chevronRight).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, CollectionsMetrics.gutter)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("library.savedQueues")
                if !favoriteLyrics.lines.isEmpty {
                    FavoriteLyricsSection(lines: favoriteLyrics.lines, onOpen: openFavorite, onRemove: favoriteLyrics.remove)
                }
                let onDevice = LibraryShelves.onDevice(settings: settings, downloadedPlaylists: store.service.downloadedPlaylists,
                                                       devicePlaylists: store.devicePlaylists.playlists)
                let downloadedIDs = Set(store.service.downloadedPlaylists.map { LocalBrowseID.playlistPrefix + $0.id })
                if libraryFilter == .all {
                    let visible = LibraryShelfFilter.apply([onDevice], filter: .all, query: query)
                    ForEach(visible, id: \.title) { shelf in
                        LibraryGridShelf(shelf: shelf, onOpen: open) { showAll(shelf) }
                    }
                } else if libraryFilter == .downloaded {
                    let visible = LibraryShelfFilter.apply([onDevice], filter: .downloaded, query: query,
                                                           downloadedBrowseIDs: downloadedIDs)
                    if let shelf = visible.first {
                        LibraryGridShelf(shelf: shelf, onOpen: open) { showAll(shelf) }
                    } else {
                        MessageState(message: L10n.tr("library_filter_empty"))
                    }
                }
                if !store.service.isSignedIn {
                    let playlists = HomeShelf(title: YTMusicRepository.playlistsShelfTitle,
                                              items: LibraryShelves.cards(store.devicePlaylists.playlists))
                    let visible = LibraryShelfFilter.apply([playlists], filter: libraryFilter, query: query)
                    if libraryFilter == .all || libraryFilter == .playlists {
                        ForEach(visible, id: \.title) { shelf in playlistShelf(shelf, pinned: []) }
                    }
                    if libraryFilter == .all && query.isEmpty {
                        MessageState(message: L10n.librarySignInDescription, actionLabel: L10n.signIn) {
                            model.router.present(.googleSignIn)
                        }
                    } else if visible.isEmpty && libraryFilter != .downloaded {
                        MessageState(message: L10n.tr("library_filter_empty"))
                    }
                } else {
                    switch store.library {
                    case .loading:
                        ForEach(0..<3, id: \.self) { _ in ShelfSkeleton().padding(.bottom, 26) }
                    case .error(let message):
                        MessageState(message: message, actionLabel: L10n.retry) {
                            Task { await store.loadLibrary() }
                        }
                    case .success(let page):
                        accountShelves(page, downloadedIDs: downloadedIDs)
                    }
                }
            }
        }
        .collectionsListBottomInset()
        .navigationTitle(L10n.library)
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, prompt: L10n.searchThisList)
        .refreshable {
            async let replay: Void = store.loadReplay()
            if store.service.isSignedIn { await store.refreshLibrary() }
            await replay
        }
        .task(id: store.service.listenerKey) {
            await store.loadLibraryIfNeeded()
            await store.libraryShown()
        }
        .task { await store.loadReplay() }
        .onChange(of: player.currentSong?.videoId) { _, videoId in
            guard let pendingFavorite, videoId == pendingFavorite.song.videoId else { return }
            if let timeMs = pendingFavorite.timeMs { player.seek(to: Double(timeMs) / 1_000) }
            self.pendingFavorite = nil
        }
        .sheet(isPresented: $importingSpotify) {
            SpotifyImportSheet().inAppLayoutDirection()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.library")
    }

    @ViewBuilder
    private func accountShelves(_ page: LibraryPage, downloadedIDs: Set<String>) -> some View {
        let pinned = settings.pinnedPlaylists
        let playlistsTitle = YTMusicRepository.playlistsShelfTitle
        let shelves = page.shelves.map { shelf in
            shelf.title == playlistsTitle ? shelf.pinnedFirst(pinned) : shelf
        }
        let visible = LibraryShelfFilter.apply(shelves, filter: libraryFilter, query: query,
                                               downloadedBrowseIDs: downloadedIDs)
        if (libraryFilter == .all || libraryFilter == .playlists) && query.isEmpty
            && !visible.contains(where: { $0.title == playlistsTitle }) {
            playlistShelf(HomeShelf(title: playlistsTitle, items: []), pinned: pinned)
        }
        ForEach(visible, id: \.title) { shelf in
            if shelf.title == playlistsTitle {
                playlistShelf(shelf, pinned: pinned)
            } else {
                LibraryGridShelf(shelf: shelf, onOpen: open) { showAll(shelf) }
            }
        }
        if visible.isEmpty && libraryFilter != .downloaded
            && !(query.isEmpty && (libraryFilter == .all || libraryFilter == .playlists)) {
            MessageState(message: L10n.tr("library_filter_empty"))
        }
    }

    /// The one shelf that can be written to: the tiles that create a playlist lead it while it is
    /// empty and follow its playlists once it has some (Android's PlaylistShelf). Signed out only
    /// Import Spotify is drawn, always first: Android's New playlist makes nothing then.
    private func playlistShelf(_ shelf: HomeShelf, pinned: [String]) -> some View {
        LibraryGridShelf(shelf: shelf, pinned: pinned, onOpen: open,
                         cardsPlacement: store.service.isSignedIn ? PlaylistShelfCards.placement(in: shelf) : .leading, cards: {
            HStack(alignment: .top, spacing: CollectionsMetrics.gridSpacing) {
                if store.service.isSignedIn {
                    NewShelfCard(label: L10n.newPlaylist, subtitle: L10n.savedToYoutubeMusic) {
                        model.router.present(.playlistPicker([]))
                    }
                }
                NewShelfCard(label: L10n.importSpotify, subtitle: L10n.importSpotifySubtitle, symbol: AppSymbol.download,
                             logo: "SpotifyLogo", identifier: "library.importSpotifyCard") {
                    importingSpotify = true
                }
            }
        }, onShowAll: { showAll(shelf) })
    }

    private func openFavorite(_ favorite: FavoriteLyricLine) {
        if player.currentSong?.videoId == favorite.song.videoId {
            if let timeMs = favorite.timeMs { player.seek(to: Double(timeMs) / 1_000) }
            return
        }
        pendingFavorite = favorite
        player.playSong(favorite.song, source: QueueSource(title: L10n.favoriteLyrics, type: .history))
    }

    private func open(_ item: ShelfItem) {
        guard let browse = item.asBrowseItem() else { return }
        model.router.open(AppRoute.browse(browse.browseId, seed: browse))
    }

    private func showAll(_ shelf: HomeShelf) {
        model.router.open(.libraryShowAll(browseId: LibraryShelves.key(for: shelf), title: localizedLibraryShelfTitle(shelf.title)))
    }
}

private struct FavoriteLyricsSection: View {
    let lines: [FavoriteLyricLine]
    let onOpen: (FavoriteLyricLine) -> Void
    let onRemove: (FavoriteLyricLine) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CollectionsSectionHeader(title: L10n.favoriteLyrics)
            ForEach(lines) { favorite in
                HStack(spacing: 12) {
                    Button { onOpen(favorite) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(favorite.text).font(.body.weight(.semibold)).foregroundStyle(Color(.label))
                                .multilineTextAlignment(.leading).lineLimit(3)
                            HStack(spacing: 6) {
                                Text(favorite.song.title)
                                Text("·")
                                Text(favorite.song.artist)
                                if let timeMs = favorite.timeMs {
                                    Text("·")
                                    Text(String(format: "%d:%02d", timeMs / 60_000, (timeMs / 1_000) % 60))
                                }
                            }
                            .font(.caption).foregroundStyle(Color(.secondaryLabel)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library.favoriteLyric")
                    Button { onRemove(favorite) } label: {
                        Image(systemName: "bookmark.slash")
                            .foregroundStyle(Color(.secondaryLabel))
                            .frame(width: 40, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L10n.removeFavoriteLyric)
                }
                .padding(.horizontal, CollectionsMetrics.gutter)
                .padding(.vertical, 8)
            }
        }
        .padding(.bottom, 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.favoriteLyrics")
    }
}

/// Compact category chips for filtering the Library without changing its shelf order.
private struct LibraryFilterChips: View {
    @Binding var selection: LibraryFilter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LibraryFilter.allCases) { filter in
                    Button {
                        selection = filter
                    } label: {
                        Text(filter.title)
                            .font(CollectionsType.label)
                            .foregroundStyle(selection == filter ? Color(.systemBackground) : Color.primary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(selection == filter ? Color.accentColor : Color(.secondarySystemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == filter ? .isSelected : [])
                    .accessibilityIdentifier("library.filter.\(filter.rawValue)")
                }
            }
            .padding(.horizontal, CollectionsMetrics.gutter)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.filters")
    }
}

/// Where the Library's shelves come from, shared with the "Show all" page.
enum LibraryShelves {
    /// "Show all" keys for the Library's own shelves; anything else a Show all page is handed is a
    /// real browse id (a Home shelf's "more").
    static let keyPrefix = "library:shelf:"

    static func key(for shelf: HomeShelf) -> String { keyPrefix + shelf.title }

    /// The link that opens the connected Spotify account (LibraryPhoneParts.kt's
    /// SPOTIFY_BROWSE_ID); `AppRoute.browse` maps it to `.spotify`, not a browse page.
    static let spotifyBrowseID = "app:spotify"

    /// Android's Spotify link under Replay (LibraryPhoneParts.kt), only while signed in to Spotify.
    @MainActor
    static func spotifyLink(settings: AppSettings) -> ShelfItem? {
        guard SpotifyAccount.isConnected(settings) else { return nil }
        return ShelfItem(title: L10n.spotify, subtitle: L10n.spotifyLibrarySubtitle, thumbnailUrl: nil, videoId: nil,
                         browseId: spotifyBrowseID)
    }

    /// The On device shelf (LibraryScreen.kt): the two device folders, the two network shares
    /// (saying whether they are set up), each playlist downloaded whole — billed with the credit it
    /// was downloaded with, which is also what its page reads its header from — then each playlist
    /// kept on this device, newest first (MainActivity's `localPlaylistItems`). "Download all" on a
    /// kept playlist files a second copy under its page id; only the kept card, which can be renamed
    /// and deleted, shows while it exists.
    @MainActor
    static func onDevice(settings: AppSettings, downloadedPlaylists: [SavedCollection],
                         devicePlaylists: [DevicePlaylist] = []) -> HomeShelf {
        let remotes: [ShelfItem] = [
            ShelfItem(title: L10n.webdav, subtitle: settings.webdavUrl.isEmpty ? L10n.webdavNotConfigured : L10n.webdavSubtitle,
                      thumbnailUrl: nil, videoId: nil, browseId: LocalBrowseID.webDAV),
            ShelfItem(title: L10n.smb, subtitle: settings.smbHost.isEmpty || settings.smbShare.isEmpty ? L10n.smbNotConfigured : L10n.smbSubtitle,
                      thumbnailUrl: nil, videoId: nil, browseId: LocalBrowseID.smb),
        ]
        let kept = Set(devicePlaylists.map(\.browseId))
        let playlists = downloadedPlaylists.filter { !kept.contains($0.id) }.map { playlist in
            ShelfItem(title: playlist.title, subtitle: playlist.subtitle.isEmpty ? L10n.downloadedPlaylist : playlist.subtitle,
                      thumbnailUrl: playlist.thumbnailUrl, videoId: nil, browseId: LocalBrowseID.playlistPrefix + playlist.id)
        }
        return HomeShelf(title: L10n.onDevice, items: [
            ShelfItem(title: L10n.downloads, subtitle: L10n.downloadedSongs, thumbnailUrl: nil, videoId: nil, browseId: LocalBrowseID.downloads),
            ShelfItem(title: L10n.localMusic, subtitle: L10n.audioFilesOnDevice, thumbnailUrl: nil, videoId: nil, browseId: LocalBrowseID.all),
            ShelfItem(title: DownloadsText.offlineBackup, subtitle: DownloadsText.offlineBackupSubtitle, thumbnailUrl: nil, videoId: nil,
                      browseId: LocalBrowseID.offlineBackup),
        ] + remotes + playlists + cards(devicePlaylists))
    }

    /// A card for each playlist kept on this device, in the store's order: newest first.
    static func cards(_ devicePlaylists: [DevicePlaylist]) -> [ShelfItem] {
        devicePlaylists.map(\.browseItem).map { card in
            ShelfItem(title: card.title, subtitle: card.subtitle, thumbnailUrl: card.thumbnailUrl, videoId: nil, browseId: card.browseId)
        }
    }
}

/// A Library shelf (LibraryScreen.kt's LibraryGridShelf): the heading with "Show all" when more
/// than five slots' worth is there, and a sideways row of at most five cards — a slot of tiles
/// counting against the cap.
struct LibraryGridShelf<Cards: View>: View {
    let shelf: HomeShelf
    var pinned: [String] = []
    let onOpen: (ShelfItem) -> Void
    /// Tiles that aren't the shelf's own items; they take one of the row's slots.
    let cards: Cards?
    var cardsPlacement: PlaylistShelfCards.Placement = .leading
    let onShowAll: () -> Void

    init(shelf: HomeShelf, pinned: [String] = [], onOpen: @escaping (ShelfItem) -> Void,
         cardsPlacement: PlaylistShelfCards.Placement, @ViewBuilder cards: () -> Cards, onShowAll: @escaping () -> Void) {
        self.shelf = shelf
        self.pinned = pinned
        self.onOpen = onOpen
        self.cards = cards()
        self.cardsPlacement = cardsPlacement
        self.onShowAll = onShowAll
    }

    var body: some View {
        let row = shelf.libraryRow(hasLeadingCard: cards != nil)
        VStack(alignment: .leading, spacing: 0) {
            CollectionsSectionHeader(title: localizedLibraryShelfTitle(shelf.title), subtitle: shelf.subtitle,
                                     onShowAll: row.showsShowAll ? onShowAll : nil)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: CollectionsMetrics.gridSpacing) {
                    if cardsPlacement == .leading, let cards { cards }
                    ForEach(Array(row.items.enumerated()), id: \.offset) { _, item in
                        LibraryShelfCard(item: item, isPinned: item.browseId.map(pinned.contains) ?? false)
                            .onTapGesture { onOpen(item) }
                            .shelfCardContextMenu(item)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityIdentifier("libraryCard")
                    }
                    if cardsPlacement == .trailing, let cards { cards }
                }
                .padding(.horizontal, CollectionsMetrics.gutter)
            }
            .scrollClipDisabled()
        }
        .padding(.bottom, 26)
        // A container, so the heading's Show all and the cards keep their own identifiers.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("libraryShelf")
    }
}

extension LibraryGridShelf where Cards == EmptyView {
    init(shelf: HomeShelf, pinned: [String] = [], onOpen: @escaping (ShelfItem) -> Void,
         onShowAll: @escaping () -> Void) {
        self.shelf = shelf
        self.pinned = pinned
        self.onOpen = onOpen
        self.cards = nil
        self.onShowAll = onShowAll
    }
}

/// Where the Playlists shelf's creation tiles go (Android 400ca7031): first on an empty shelf, so
/// they are what a new account sees, and after the playlists once there are some.
enum PlaylistShelfCards {
    enum Placement { case leading, trailing }

    static func placement(in shelf: HomeShelf) -> Placement {
        shelf.items.isEmpty ? .leading : .trailing
    }
}

/// One of Android's Library links (LibraryScreen.kt's LibraryLinkList): a service's mark in the
/// text colour, its name and a chevron, under the Replay cards.
private struct LibraryLinkRow: View {
    let item: ShelfItem
    let logo: String
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 24

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(logo)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color(.label))
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)
                Text(item.title)
                    .font(.body)
                    .foregroundStyle(Color(.label))
                    .lineLimit(1)
                Spacer(minLength: 8)
                SettingsChevron()
            }
            .frame(minHeight: 54)
            .padding(.horizontal, CollectionsMetrics.gutter)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
        .padding(.bottom, 22)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library.spotify")
    }
}
