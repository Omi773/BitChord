import BitChordCore
import Downloads
import InnerTube
import PlaybackQueue
import Replay
import SwiftUI

/// The Library tab (ports ui/screens/LibraryScreen.kt, placed the way MainActivity.kt places it).
///
/// Top to bottom: Replay (its banner before there is listening to show, then its wallet cards),
/// the Spotify link while connected, On device, then signed-out playlists and sign-in or the
/// signed-in account's playlists, albums, artists and subscriptions. Shelves are full-width rows;
/// playlist creation and import stay in the playlist section, and pinned playlists lead it. Holding
/// a row opens its menu; pull to refresh fetches the feed again. History, downloads and the account
/// photo are in the shared top bar (Features/Account).
struct LibraryScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerController.self) private var player
    @State private var importingSpotify = false
    @State private var editingCategories = false
    @State private var query = ""
    @State private var onDeviceMusic: [Song] = []
    @State private var isLoadingOnDeviceMusic = false

    private var store: CollectionsStore { CollectionsStore.shared(for: model) }

    var body: some View {
        let store = store
        let search = LibrarySearch(query)
        let trackAddedDates = settings.librarySort == .dateAdded
            ? LibraryShelves.trackAddedDates(from: model.downloadLibrary.records) : [:]
        let onDevice = LibraryShelves.onDevice(settings: settings, downloadedPlaylists: store.service.downloadedPlaylists,
                                               devicePlaylists: store.devicePlaylists.playlists, sort: settings.librarySort,
                                               trackAddedDates: trackAddedDates)
        let filteredOnDevice = search.filter(onDevice.sortedForLibrary(settings.librarySort))
        let filteredOnDeviceMusic = search.filter(onDeviceMusic.sortedForLibrary(settings.librarySort))
        let onDeviceMusicSearchKey = search.isActive ? model.downloadLibrary.saved : nil
        ScrollView {
            TabBarScrollOffsetReader()
            LazyVStack(alignment: .leading, spacing: 0) {
                libraryHeader
                if !search.isActive {
                    categoryOverview
                    ReplayEntry(cards: store.replayCards, holder: store.service.accountName,
                                memberSince: store.replayMemberSince) { _ in
                        model.router.open(.replay)
                    }
                    if let spotify = LibraryShelves.spotifyLink(settings: settings) {
                        LibraryLinkRow(item: spotify, logo: "SpotifyLogo") { open(spotify) }
                    }
                    LibraryListRow(
                        item: ShelfItem(title: L10n.importSpotify, subtitle: L10n.importSpotifySubtitle,
                                        thumbnailUrl: nil, videoId: nil, browseId: nil),
                        logo: "SpotifyLogo", identifier: "library.importSpotifyCard", isLast: true
                    ) {
                        importingSpotify = true
                    }
                }
                if !search.isActive || !filteredOnDevice.items.isEmpty || !filteredOnDeviceMusic.isEmpty || isLoadingOnDeviceMusic {
                    librarySection(filteredOnDevice, songs: filteredOnDeviceMusic, isLoadingSongs: isLoadingOnDeviceMusic)
                }
                if !store.service.isSignedIn {
                    let localPlaylists = search.filter(HomeShelf(title: YTMusicRepository.playlistsShelfTitle,
                                                                  items: LibraryShelves.cards(store.devicePlaylists.playlists))
                        .sortedForLibrary(settings.librarySort))
                    if search.isActive && !localPlaylists.items.isEmpty {
                        playlistShelf(localPlaylists, pinned: [], signedIn: false)
                    }
                    if search.isActive && !isLoadingOnDeviceMusic && filteredOnDevice.items.isEmpty
                        && filteredOnDeviceMusic.isEmpty && localPlaylists.items.isEmpty {
                        ContentUnavailableView.search(text: search.query)
                            .padding(.vertical, 48)
                            .accessibilityIdentifier("library.search.empty")
                    }
                    MessageState(message: L10n.librarySignInDescription, actionLabel: L10n.signIn) {
                        model.router.present(.googleSignIn)
                    }
                } else {
                    switch store.library {
                    case .loading:
                        ListSkeleton(rows: 8).padding(.vertical, 10)
                    case .error(let message):
                        MessageState(message: message, actionLabel: L10n.retry) {
                            Task { await store.loadLibrary() }
                        }
                    case .success(let page):
                        if search.isActive { accountShelves(page, search: search) }
                        if search.isActive && !isLoadingOnDeviceMusic
                            && search.matchingCount(in: page.shelves) + filteredOnDevice.items.count + filteredOnDeviceMusic.count == 0 {
                            ContentUnavailableView.search(text: search.query)
                                .padding(.vertical, 48)
                                .accessibilityIdentifier("library.search.empty")
                        }
                    }
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .scrollContentBackground(.hidden)
        .preferredColorScheme(.dark)
        .minimizesTabBarOnScroll()
        .collectionsListBottomInset()
        .toolbar(.hidden, for: .navigationBar)
        .refreshable {
            async let replay: Void = store.loadReplay()
            if store.service.isSignedIn { await store.refreshLibrary() }
            await replay
        }
        .task(id: store.service.listenerKey) {
            await store.loadLibraryIfNeeded()
            await store.libraryShown()
        }
        .task(id: onDeviceMusicSearchKey) {
            await loadOnDeviceMusic(searching: search.isActive)
        }
        .task { await store.loadReplay() }
        .sheet(isPresented: $importingSpotify) {
            SpotifyImportSheet().inAppLayoutDirection()
        }
        .sheet(isPresented: $editingCategories) {
            LibraryCategoryEditor(serialized: settings.libraryCategories) { settings.libraryCategories = $0 }
                .presentationDetents([.medium, .large])
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.library")
    }

    private var libraryHeader: some View {
        VStack(spacing: 14) {
            HStack {
                Text(L10n.library)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                HStack(spacing: 0) {
                    Button {
                        if store.service.isSignedIn {
                            model.router.present(.playlistPicker([]))
                        } else {
                            model.router.present(.googleSignIn)
                        }
                    } label: {
                        Image(systemName: "text.badge.plus")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.newPlaylist)
                    .accessibilityIdentifier("library.newPlaylist")

                    Button { editingCategories = true } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit Categories")
                    .accessibilityIdentifier("library.editCategories")
                }
                .padding(3)
                .background { LibraryGlassSurface(shape: Capsule(), interactive: true) }
            }

            LibrarySearchField(text: $query, prompt: L10n.searchThisList)
        }
        .padding(.horizontal, AppTheme.gutter)
        .padding(.top, 8)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var categoryOverview: some View {
        let categories = LibraryCategoryConfiguration(serialized: settings.libraryCategories).visibleOrder
        VStack(alignment: .leading, spacing: 0) {
            if categories.isEmpty {
                Text("No categories are shown. Choose Edit to add one.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.58))
                    .padding(.horizontal, AppTheme.gutter)
                    .padding(.vertical, 20)
            } else {
                ForEach(Array(categories.enumerated()), id: \.element.id) { index, category in
                    HStack(spacing: 14) {
                        Button {
                            model.router.open(.libraryCategory(category))
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: category.symbol)
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(.white)
                                    .frame(width: 28)
                                    .accessibilityHidden(true)
                                Text(category.title)
                                    .font(.system(size: 17, weight: .regular))
                                    .foregroundStyle(.white)
                                Spacer(minLength: 0)
                                Image(systemName: AppSymbol.chevronRight)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.42))
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("library.category.\(category.rawValue)")

                        if category == .playlists && store.service.isSignedIn {
                            Button { model.router.present(.playlistPicker([])) } label: {
                                Image(systemName: AppSymbol.plus)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.82))
                                    .frame(width: 40, height: 40)
                                    .background(Color.white.opacity(0.1), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L10n.newPlaylist)
                            .accessibilityIdentifier("library.category.newPlaylist")
                        }
                    }
                    .padding(.leading, AppTheme.gutter)
                    .padding(.trailing, AppTheme.gutter - 4)
                    .frame(minHeight: 64)
                    if index < categories.count - 1 {
                        Rectangle()
                            .fill(Color.white.opacity(0.12))
                            .frame(height: 0.5)
                            .padding(.leading, AppTheme.gutter + 42)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .padding(.bottom, 22)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.categories")
    }

    @ViewBuilder
    private func accountShelves(_ page: LibraryPage, search: LibrarySearch) -> some View {
        let pinned = settings.pinnedPlaylists
        let playlistsTitle = YTMusicRepository.playlistsShelfTitle
        let shelves = page.shelves.map { search.filter($0.sortedForLibrary(settings.librarySort)) }
        if !search.isActive && !page.shelves.contains(where: { $0.title == playlistsTitle }) {
            playlistShelf(HomeShelf(title: playlistsTitle, items: []), pinned: pinned, signedIn: true)
        }
        ForEach(Array(shelves.enumerated()), id: \.element.title) { _, shelf in
            if shelf.title == playlistsTitle {
                if !search.isActive || !shelf.items.isEmpty {
                    playlistShelf(shelf.pinnedFirst(pinned), pinned: pinned, signedIn: true)
                }
            } else if !search.isActive || !shelf.items.isEmpty {
                librarySection(shelf)
            }
        }
    }

    private func librarySection(_ shelf: HomeShelf, songs: [Song] = [], isLoadingSongs: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CollectionsSectionHeader(title: localizedLibraryShelfTitle(shelf.title), subtitle: shelf.subtitle)
            ForEach(Array(shelf.items.enumerated()), id: \.offset) { index, item in
                LibraryListRow(item: item, isLast: index == shelf.items.count - 1 && songs.isEmpty && !isLoadingSongs) {
                    open(item)
                }
                .shelfCardContextMenu(item)
            }
            ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                CollectionsSongRow(song: song, downloadedTint: .secondary) {
                    player.play(songs, startAt: index,
                                source: QueueSource(title: L10n.onDevice, type: .browse, id: LocalBrowseID.all))
                } onMore: {
                    model.router.present(.songActions(song))
                }
                if index < songs.count - 1 { RowDivider(color: Color(.separator).opacity(0.5)) }
            }
            if isLoadingSongs {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
            }
        }
        .padding(.bottom, 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("libraryShelf")
    }

    /// Playlist creation and import stay in the playlist section: they lead an empty section and
    /// follow its saved playlists once there are rows to show.
    private func playlistShelf(_ shelf: HomeShelf, pinned: [String], signedIn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CollectionsSectionHeader(title: localizedLibraryShelfTitle(shelf.title), subtitle: shelf.subtitle)
            if shelf.items.isEmpty { playlistActions(signedIn: signedIn) }
            ForEach(Array(shelf.items.enumerated()), id: \.offset) { _, item in
                LibraryListRow(
                    item: item,
                    isPinned: item.browseId.map(pinned.contains) ?? false,
                    isLast: false
                ) {
                    open(item)
                }
                .shelfCardContextMenu(item)
            }
            if !shelf.items.isEmpty { playlistActions(signedIn: signedIn) }
        }
        .padding(.bottom, 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("libraryShelf")
    }

    @ViewBuilder
    private func playlistActions(signedIn: Bool) -> some View {
        if signedIn {
            LibraryListRow(
                item: ShelfItem(title: L10n.newPlaylist, subtitle: L10n.savedToYoutubeMusic, thumbnailUrl: nil, videoId: nil, browseId: nil),
                symbol: AppSymbol.plus,
                identifier: "library.newPlaylist",
                isLast: false
            ) {
                model.router.present(.playlistPicker([]))
            }
        }
        LibraryListRow(
            item: ShelfItem(title: L10n.importSpotify, subtitle: L10n.importSpotifySubtitle, thumbnailUrl: nil, videoId: nil, browseId: nil),
            logo: "SpotifyLogo",
            identifier: "library.importSpotifyCard",
            isLast: true
        ) {
            importingSpotify = true
        }
    }

    private func loadOnDeviceMusic(searching: Bool) async {
        guard searching else {
            onDeviceMusic = []
            isLoadingOnDeviceMusic = false
            return
        }
        isLoadingOnDeviceMusic = true
        let songs = await model.downloadLibrary.listSongs(includeImported: true)
        guard !Task.isCancelled else { return }
        onDeviceMusic = songs
        isLoadingOnDeviceMusic = false
    }

    private func open(_ item: ShelfItem) {
        guard let browse = item.asBrowseItem() else { return }
        model.router.open(AppRoute.browse(browse.browseId, seed: browse))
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
                         devicePlaylists: [DevicePlaylist] = [], sort: LibrarySort = .default,
                         trackAddedDates: [String: Int64] = [:]) -> HomeShelf {
        let remotes: [ShelfItem] = [
            ShelfItem(title: L10n.webdav, subtitle: settings.webdavUrl.isEmpty ? L10n.webdavNotConfigured : L10n.webdavSubtitle,
                      thumbnailUrl: nil, videoId: nil, browseId: LocalBrowseID.webDAV),
            ShelfItem(title: L10n.smb, subtitle: settings.smbHost.isEmpty || settings.smbShare.isEmpty ? L10n.smbNotConfigured : L10n.smbSubtitle,
                      thumbnailUrl: nil, videoId: nil, browseId: LocalBrowseID.smb),
        ]
        let kept = Set(devicePlaylists.map(\.browseId))
        let downloadedItems = downloadedPlaylists.filter { !kept.contains($0.id) }.enumerated().map { index, playlist in
            let item = ShelfItem(title: playlist.title, subtitle: playlist.subtitle.isEmpty ? L10n.downloadedPlaylist : playlist.subtitle,
                                 thumbnailUrl: playlist.thumbnailUrl, videoId: nil, browseId: LocalBrowseID.playlistPrefix + playlist.id)
            let added = playlist.videoIds.compactMap { trackAddedDates[$0] }.max() ?? .min
            return (item: item, added: added, order: index)
        }
        let keptItems = devicePlaylists.enumerated().map { index, playlist in
            let item = ShelfItem(title: playlist.title, subtitle: L10n.localPlaylistSubtitle(playlist.songs.count),
                                 thumbnailUrl: playlist.songs.lazy.compactMap(\.thumbnailUrl).first(where: { !$0.isEmpty }),
                                 videoId: nil, browseId: playlist.browseId)
            let stamp = playlist.id.split(separator: "_").last.map(String.init) ?? ""
            return (item: item, added: Int64(stamp) ?? .min, order: downloadedItems.count + index)
        }
        let playlistItems: [ShelfItem]
        if sort == .dateAdded {
            playlistItems = (downloadedItems + keptItems).sorted { lhs, rhs in
                lhs.added == rhs.added ? lhs.order < rhs.order : lhs.added > rhs.added
            }.map(\.item)
        } else {
            playlistItems = downloadedItems.map(\.item) + keptItems.map(\.item)
        }
        return HomeShelf(title: L10n.onDevice, items: [
            ShelfItem(title: L10n.downloads, subtitle: L10n.downloadedSongs, thumbnailUrl: nil, videoId: nil, browseId: LocalBrowseID.downloads),
            ShelfItem(title: L10n.localMusic, subtitle: L10n.audioFilesOnDevice, thumbnailUrl: nil, videoId: nil, browseId: LocalBrowseID.all),
            ShelfItem(title: DownloadsText.offlineBackup, subtitle: DownloadsText.offlineBackupSubtitle, thumbnailUrl: nil, videoId: nil,
                      browseId: LocalBrowseID.offlineBackup),
        ] + remotes + playlistItems)
    }

    static func trackAddedDates(from records: [String: SavedTrackRecord]) -> [String: Int64] {
        var dates: [String: Int64] = [:]
        for (videoId, record) in records {
            if let added = record.dateAddedSeconds { dates[videoId] = added }
        }
        return dates
    }

    /// A card for each playlist kept on this device, in the store's order: newest first.
    static func cards(_ devicePlaylists: [DevicePlaylist]) -> [ShelfItem] {
        devicePlaylists.map(\.browseItem).map { card in
            ShelfItem(title: card.title, subtitle: card.subtitle, thumbnailUrl: card.thumbnailUrl, videoId: nil, browseId: card.browseId)
        }
    }
}

/// One full-width Library row: artwork and two lines of type, with the same hold menu and open
/// action the old shelf card offered.
private struct LibraryListRow: View {
    let item: ShelfItem
    var isPinned = false
    var symbol: String?
    var logo: String?
    var identifier = "libraryCard"
    var isLast = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                artwork
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(item.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(L10n.pinned)
                        }
                    }
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: AppSymbol.chevronRight)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .flipsForRightToLeftLayoutDirection(true)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, CollectionsMetrics.gutter)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .overlay(alignment: .bottom) {
                if !isLast {
                    Rectangle()
                        .fill(Color.primary.opacity(0.12))
                        .frame(height: 0.5)
                        .padding(.leading, CollectionsMetrics.rowDividerInset)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private var artwork: some View {
        if let logo {
            Image(logo)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(.primary)
                .padding(15)
                .frame(width: 56, height: 56)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemFill)))
                .accessibilityHidden(true)
        } else if let symbol = symbol ?? localSymbol {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 56, height: 56)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor.opacity(0.12)))
                .accessibilityHidden(true)
        } else if item.asBrowseItem()?.type == .artist {
            ArtworkImage(item.thumbnailUrl, pixels: ArtworkSize.row, cornerRadius: 0)
                .frame(width: 56, height: 56)
                .clipShape(Circle())
                .background(Circle().fill(Color(.secondarySystemFill)))
                .accessibilityHidden(true)
        } else {
            ArtworkImage(item.thumbnailUrl, pixels: ArtworkSize.row, cornerRadius: 0)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemFill)))
                .accessibilityHidden(true)
        }
    }

    private var localSymbol: String? {
        guard let browseId = item.browseId else { return nil }
        switch browseId {
        case LocalBrowseID.downloads: return AppSymbol.download
        case LocalBrowseID.all: return "music.note.house.fill"
        case LocalBrowseID.offlineBackup: return "icloud.slash.fill"
        case LocalBrowseID.webDAV: return "folder.fill"
        case LocalBrowseID.smb: return "externaldrive.fill"
        default: return browseId.hasPrefix(LocalBrowseID.playlistPrefix) ? "music.note.list" : nil
        }
    }
}

/// A full-width service row beneath Replay, using the same artwork, two-line text and divider as
/// the Library's content rows.
private struct LibraryLinkRow: View {
    let item: ShelfItem
    let logo: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(logo)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color(.label))
                    .padding(15)
                    .frame(width: 56, height: 56)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemFill)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: AppSymbol.chevronRight)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .flipsForRightToLeftLayoutDirection(true)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, CollectionsMetrics.gutter)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(height: 0.5)
                    .padding(.leading, CollectionsMetrics.rowDividerInset)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
        .padding(.bottom, 20)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library.spotify")
    }
}
