import BitChordCore
import Downloads
import InnerTube
import PlaybackQueue
import SwiftUI

/// One Library category, kept on the Library tab's existing navigation stack.
struct LibraryCategoryScreen: View {
    let category: LibraryCategory

    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var sort = LibraryCategorySort.recentlyAdded
    @State private var downloadedOnly = false
    @State private var albumCompletionFilter = LibraryAlbumCompletionFilter.all
    @State private var viewType = LibraryViewType.list
    @State private var downloadedSongs: [Song] = []
    @State private var isLoadingDownloads = true
    @State private var downloadedBrowseIDs = Set<String>()
    @State private var albumTrackIDs: [String: [String]] = [:]
    @State private var isLoadingDownloadedFilter = false
    @State private var isLoadingAlbumTrackIDs = false
    @State private var isSelectingSongs = false
    @State private var selectedSongIDs = Set<String>()
    @State private var isSelectingDownloadedSongs = false
    @State private var selectedDownloadedSongIDs = Set<String>()
    @State private var isConfirmingDownloadedSongRemoval = false
    @State private var storageReclaimedNotice: LibraryStorageReclaimedNotice?
    @State private var isSelectingAlbums = false
    @State private var selectedAlbumIDs = Set<String>()
    @State private var isSelectingPlaylists = false
    @State private var selectedPlaylistIDs = Set<String>()

    private var store: CollectionsStore { CollectionsStore.shared(for: model) }
    private var page: LibraryPage? { store.library.value }
    private var source: QueueSource {
        QueueSource(title: category.title, type: .browse, id: "library.category.\(category.rawValue)")
    }

    private var browseItems: [ShelfItem] {
        let items = LibraryCategoryData.browseItems(
            for: category,
            page: page,
            devicePlaylists: store.devicePlaylists.playlists
        )
        guard category == .playlists else { return items }
        let pinned = HomeShelf(title: category.title, items: items).pinnedFirst(settings.pinnedPlaylists).items
        let pinnedIDs = Set(settings.pinnedPlaylists)
        return pinned.filter { pinnedIDs.contains($0.browseId ?? "") }
            + LibraryCategoryData.sorted(pinned.filter { !pinnedIDs.contains($0.browseId ?? "") }, by: sort)
    }

    private var downloadedAlbumTrackCounts: [String: Int] {
        guard category == .albums else { return [:] }
        let downloadedIDs = Set(model.downloadLibrary.records.values
            .filter { $0.origin == .download }
            .map(\.videoId))
        var counts: [String: Int] = [:]
        for (browseId, trackIDs) in albumTrackIDs {
            counts[browseId] = Set(trackIDs).intersection(downloadedIDs).count
        }
        return counts
    }

    private var filteredBrowseItems: [ShelfItem] {
        var items = LibraryCategoryData.sorted(
            browseItems, by: sort, downloadedTrackCounts: downloadedAlbumTrackCounts
        )
        items = LibrarySearch(query).filter(HomeShelf(title: category.title, items: items)).items
        if category == .albums && albumCompletionFilter != .all {
            let downloadedIDs = Set(model.downloadLibrary.records.values
                .filter { $0.origin == .download }
                .map(\.videoId))
            items = items.filter { item in
                albumCompletionFilter.matches(
                    trackIDs: item.browseId.flatMap { albumTrackIDs[$0] },
                    downloadedTrackIDs: downloadedIDs
                )
            }
        }
        if downloadedOnly { items = items.filter { item in item.browseId.map(downloadedBrowseIDs.contains) ?? false } }
        return items
    }

    private var sourceSongs: [Song] {
        category == .downloaded ? downloadedSongs : LibraryCategoryData.songs(from: page)
    }

    private var filteredSongs: [Song] {
        var songs = LibraryCategoryData.sorted(sourceSongs, by: sort)
        if downloadedOnly && category != .downloaded {
            songs = songs.filter { model.downloadLibrary.isDownloaded($0.videoId) }
        }
        return LibrarySearch(query).filter(songs)
    }

    private var isSongCategory: Bool { category == .songs || category == .downloaded }

    private var orderedSelectedSongs: [Song] {
        LibraryCategoryData.sorted(sourceSongs, by: sort).filter { selectedSongIDs.contains($0.videoId) }
    }

    private var orderedSelectedDownloadedSongs: [Song] {
        LibraryCategoryData.sorted(downloadedSongs, by: sort).filter { selectedDownloadedSongIDs.contains($0.videoId) }
    }

    private var orderedSelectedAlbums: [ShelfItem] {
        LibraryCategoryData.sorted(browseItems, by: sort, downloadedTrackCounts: downloadedAlbumTrackCounts).filter { item in
            item.browseId.map(selectedAlbumIDs.contains) ?? false
        }
    }

    private var selectablePlaylists: [ShelfItem] {
        LibraryCategoryData.sorted(browseItems, by: sort).filter { $0.browseId != nil && !isDevicePlaylist($0) }
    }

    private var orderedSelectedPlaylists: [ShelfItem] {
        selectablePlaylists.filter { item in
            item.browseId.map(selectedPlaylistIDs.contains) ?? false
        }
    }

    private var allVisibleSongsSelected: Bool {
        LibrarySongSelection.allVisibleSongsSelected(filteredSongs, selectedIDs: selectedSongIDs)
    }

    private var allVisibleDownloadedSongsSelected: Bool {
        LibrarySongSelection.allVisibleSongsSelected(filteredSongs, selectedIDs: selectedDownloadedSongIDs)
    }

    private var visibleAlbumIDs: [String] {
        filteredBrowseItems.compactMap(\.browseId)
    }

    private var allVisibleAlbumsSelected: Bool {
        LibraryAlbumSelection.allVisibleAlbumsSelected(visibleAlbumIDs, selectedIDs: selectedAlbumIDs)
    }

    private var downloadFilterTaskKey: String {
        guard downloadedOnly && !isSongCategory else { return "" }
        return browseItems.compactMap(\.browseId).joined(separator: "|")
    }

    private var albumTrackListTaskKey: String {
        guard category == .albums else { return "" }
        return "\(store.service.listenerKey ?? "signed-out")-\(browseItems.compactMap(\.browseId).joined(separator: "|"))"
    }

    var body: some View {
        VStack(spacing: 0) {
            controls
            Text(category.title)
                .font(.system(size: 34, weight: .bold, design: .default))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, AppTheme.gutter)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("library.category.title")

            LibrarySearchField(text: $query, prompt: L10n.searchThisList)
                .padding(.horizontal, AppTheme.gutter)
                .padding(.bottom, 8)

            if let notice = storageReclaimedNotice {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .accessibilityHidden(true)
                    Text(notice.message)
                        .font(.subheadline)
                        .lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.75))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, AppTheme.gutter)
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("library.category.storageReclaimed")
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            Group {
                if isSelectingSongs || isSelectingDownloadedSongs || isSelectingAlbums || isSelectingPlaylists {
                    if isSelectingSongs {
                        songSelectionBar
                    } else if isSelectingDownloadedSongs {
                        downloadedSongSelectionBar
                    } else if isSelectingAlbums {
                        albumSelectionBar
                    } else {
                        playlistSelectionBar
                    }
                }
            }
            .padding(.bottom, 8)
            .transition(.move(edge: .top).combined(with: .opacity))

            GeometryReader { proxy in
                ScrollView {
                    TabBarScrollOffsetReader()
                    categoryContent(minHeight: proxy.size.height)
                }
                .minimizesTabBarOnScroll()
                .collectionsListBottomInset()
                .refreshable {
                    if store.service.isSignedIn { await store.refreshLibrary() }
                    await loadDownloadedSongs()
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
        .preferredColorScheme(.dark)
        .task(id: "\(store.service.listenerKey ?? "signed-out")-\(model.downloadLibrary.records.count)") {
            await store.loadLibraryIfNeeded()
            await store.libraryShown()
            await loadDownloadedSongs()
        }
        .task(id: downloadFilterTaskKey) { await refreshDownloadedBrowseFilter() }
        .task(id: albumTrackListTaskKey) { await refreshAlbumTrackIDs() }
        .task(id: storageReclaimedNotice?.id) {
            guard let noticeID = storageReclaimedNotice?.id else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, storageReclaimedNotice?.id == noticeID else { return }
            withAnimation(.easeOut(duration: 0.2)) { storageReclaimedNotice = nil }
        }
        .confirmationDialog(L10n.deleteDownload, isPresented: $isConfirmingDownloadedSongRemoval, titleVisibility: .visible) {
            Button(L10n.delete, role: .destructive, action: deleteSelectedDownloadedSongs)
                .accessibilityIdentifier("library.category.confirmDownloadedSelectionDelete")
            Button(L10n.cancel, role: .cancel) {}
                .accessibilityIdentifier("library.category.cancelDownloadedSelectionDelete")
        } message: {
            Text(L10n.deleteDownloadConfirmation(L10n.songCountPlural(orderedSelectedDownloadedSongs.count)))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.libraryCategory.\(category.rawValue)")
    }

    private var controls: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(LibraryGlassButtonStyle(shape: Circle()))
            .accessibilityLabel(L10n.back)
            .accessibilityIdentifier("library.category.back")

            Spacer()

            HStack(spacing: 0) {
                if category == .songs && !isSelectingSongs {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedSongIDs.removeAll()
                            isSelectingSongs = true
                        }
                    } label: {
                        Label("Select", systemImage: "checklist")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(filteredSongs.isEmpty)
                    .accessibilityLabel("Select Songs")
                    .accessibilityIdentifier("library.category.select")
                } else if category == .downloaded && !isSelectingDownloadedSongs {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedDownloadedSongIDs.removeAll()
                            isSelectingDownloadedSongs = true
                        }
                    } label: {
                        Label("Select", systemImage: "checklist")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(filteredSongs.isEmpty)
                    .accessibilityLabel("Select Downloaded Songs")
                    .accessibilityIdentifier("library.category.selectDownloadedSongs")
                } else if category == .albums && !isSelectingAlbums {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedAlbumIDs.removeAll()
                            isSelectingAlbums = true
                        }
                    } label: {
                        Label("Select", systemImage: "checklist")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(filteredBrowseItems.isEmpty)
                    .accessibilityLabel("Select Albums")
                    .accessibilityIdentifier("library.category.selectAlbums")
                } else if category == .playlists && !isSelectingPlaylists {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedPlaylistIDs.removeAll()
                            isSelectingPlaylists = true
                        }
                    } label: {
                        Label("Select", systemImage: "checklist")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!filteredBrowseItems.contains { !isDevicePlaylist($0) })
                    .accessibilityLabel("Select Playlists")
                    .accessibilityIdentifier("library.category.selectPlaylists")
                }

                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(LibraryCategorySort.options(for: category)) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    if category == .albums {
                        Picker("Download Status", selection: $albumCompletionFilter) {
                            ForEach(LibraryAlbumCompletionFilter.allCases) { option in
                                Text(option.label).tag(option)
                            }
                        }
                        .accessibilityIdentifier("library.category.albumCompletionFilter")
                    } else {
                        Toggle("Downloaded Only", isOn: $downloadedOnly)
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Sort and Filter")
                .accessibilityIdentifier("library.category.sortFilter")

                if !isSelectingSongs && !isSelectingDownloadedSongs && !isSelectingAlbums && !isSelectingPlaylists {
                    Menu {
                        Button("Play All", systemImage: AppSymbol.play) { startPlayback(shuffle: false) }
                            .disabled(isSongCategory ? filteredSongs.isEmpty : filteredBrowseItems.isEmpty)
                        Button(L10n.shuffle, systemImage: AppSymbol.shuffle) { startPlayback(shuffle: true) }
                            .disabled(isSongCategory ? filteredSongs.isEmpty : filteredBrowseItems.isEmpty)
                        if !isSongCategory {
                            Divider()
                            Picker("View", selection: $viewType) {
                                Text(L10n.listView).tag(LibraryViewType.list)
                                Text("Grid").tag(LibraryViewType.grid)
                            }
                        }
                    } label: {
                        Image(systemName: AppSymbol.more)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel(L10n.more)
                    .accessibilityIdentifier("library.category.more")
                }
            }
            .padding(3)
            .background { LibraryGlassSurface(shape: Capsule(), interactive: true) }
        }
        .padding(.horizontal, AppTheme.gutter)
        .padding(.top, 4)
    }

    @ViewBuilder
    private func categoryContent(minHeight: CGFloat) -> some View {
        if category != .downloaded && store.service.isSignedIn && store.library.value == nil && store.library.isLoading {
            ListSkeleton(rows: 8)
                .frame(maxWidth: .infinity, minHeight: minHeight)
        } else if category != .downloaded, let error = store.library.errorMessage, store.service.isSignedIn, page == nil {
            MessageState(message: error, actionLabel: L10n.retry) {
                Task { await store.loadLibrary() }
            }
            .frame(minHeight: minHeight)
        } else if isSongCategory {
            if category == .downloaded && isLoadingDownloads {
                ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: minHeight)
            } else if filteredSongs.isEmpty {
                if downloadedOnly && category == .songs && isLoadingDownloadedFilter {
                    ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: minHeight)
                } else {
                    LibraryCategoryEmptyState(category: category).frame(minHeight: minHeight)
                }
            } else {
                songRows(filteredSongs)
            }
        } else if category == .albums && albumCompletionFilter != .all && isLoadingAlbumTrackIDs {
            ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: minHeight)
        } else if downloadedOnly && isLoadingDownloadedFilter {
            ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: minHeight)
        } else if filteredBrowseItems.isEmpty {
            LibraryCategoryEmptyState(category: category).frame(minHeight: minHeight)
        } else {
            browseRows(filteredBrowseItems)
        }
    }

    @ViewBuilder
    private func browseRows(_ items: [ShelfItem]) -> some View {
        let downloadedIDs = category == .albums
            ? Set(model.downloadLibrary.records.values.filter { $0.origin == .download }.map(\.videoId))
            : []
        let activeDownloads = category == .albums ? model.downloads.active : [:]
        if viewType == .grid {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 14, alignment: .top)], spacing: 18) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    if isSelectingAlbums {
                        LibraryCategoryGridCard(
                            item: item,
                            category: category,
                            selectionMode: true,
                            isSelected: item.browseId.map(selectedAlbumIDs.contains) ?? false,
                            downloadedTrackCount: downloadedTrackCount(for: item, downloadedIDs: downloadedIDs),
                            downloadProgress: albumDownloadProgress(for: item, downloadedIDs: downloadedIDs, activeDownloads: activeDownloads),
                            onSelect: { toggleAlbumSelection(item) }
                        ) { open(item) }
                    } else if isSelectingPlaylists && !isDevicePlaylist(item) {
                        LibraryCategoryGridCard(
                            item: item,
                            category: category,
                            selectionMode: true,
                            isSelected: item.browseId.map(selectedPlaylistIDs.contains) ?? false,
                            onSelect: { togglePlaylistSelection(item) }
                        ) { open(item) }
                    } else {
                        LibraryCategoryGridCard(
                            item: item,
                            category: category,
                            downloadedTrackCount: downloadedTrackCount(for: item, downloadedIDs: downloadedIDs),
                            downloadProgress: albumDownloadProgress(for: item, downloadedIDs: downloadedIDs, activeDownloads: activeDownloads)
                        ) { open(item) }
                            .shelfCardContextMenu(
                                item,
                                downloadMissingTracks: category == .albums ? { downloadMissingAlbumTracks(item) } : nil,
                                downloadMissingTracksDisabled: !hasMissingAlbumTracks(for: item, downloadedIDs: downloadedIDs)
                            )
                    }
                }
            }
            .padding(.horizontal, AppTheme.gutter)
            .padding(.top, 10)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if isSelectingAlbums {
                        LibraryCategoryBrowseRow(
                            item: item,
                            category: category,
                            selectionMode: true,
                            isSelected: item.browseId.map(selectedAlbumIDs.contains) ?? false,
                            downloadedTrackCount: downloadedTrackCount(for: item, downloadedIDs: downloadedIDs),
                            downloadProgress: albumDownloadProgress(for: item, downloadedIDs: downloadedIDs, activeDownloads: activeDownloads),
                            onSelect: { toggleAlbumSelection(item) }
                        ) { open(item) }
                    } else if isSelectingPlaylists && !isDevicePlaylist(item) {
                        LibraryCategoryBrowseRow(
                            item: item,
                            category: category,
                            selectionMode: true,
                            isSelected: item.browseId.map(selectedPlaylistIDs.contains) ?? false,
                            onSelect: { togglePlaylistSelection(item) }
                        ) { open(item) }
                    } else {
                        LibraryCategoryBrowseRow(
                            item: item,
                            category: category,
                            downloadedTrackCount: downloadedTrackCount(for: item, downloadedIDs: downloadedIDs),
                            downloadProgress: albumDownloadProgress(for: item, downloadedIDs: downloadedIDs, activeDownloads: activeDownloads)
                        ) { open(item) }
                            .shelfCardContextMenu(
                                item,
                                downloadMissingTracks: category == .albums ? { downloadMissingAlbumTracks(item) } : nil,
                                downloadMissingTracksDisabled: !hasMissingAlbumTracks(for: item, downloadedIDs: downloadedIDs)
                            )
                    }
                    if index < items.count - 1 { libraryDivider }
                }
            }
        }
    }

    private func songRows(_ songs: [Song]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                CollectionsSongRow(
                    song: song,
                    downloadedTint: .white.opacity(0.55),
                    selectionMode: isSelectingSongs || isSelectingDownloadedSongs,
                    isSelected: category == .downloaded
                        ? selectedDownloadedSongIDs.contains(song.videoId)
                        : selectedSongIDs.contains(song.videoId),
                    onSelect: {
                        if category == .downloaded { toggleDownloadedSongSelection(song) }
                        else { toggleSongSelection(song) }
                    }
                ) {
                    player.play(songs, startAt: index, source: source)
                } onMore: {
                    router.present(.songActions(song))
                }
                .accessibilityIdentifier("library.category.song")
                if index < songs.count - 1 { libraryDivider }
            }
        }
    }

    private var songSelectionBar: some View {
        HStack(spacing: 10) {
            Text("\(orderedSelectedSongs.count) \(L10n.selected)")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("library.category.selectionCount")

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedSongIDs = LibrarySongSelection.selectingVisibleSongs(filteredSongs, selectedIDs: selectedSongIDs)
                }
            } label: {
                Image(systemName: AppSymbol.check)
                    .fontWeight(.semibold)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .disabled(filteredSongs.isEmpty || allVisibleSongsSelected)
            .accessibilityLabel(L10n.selectAll)
            .accessibilityIdentifier("library.category.selectAll")

            Button(action: presentPlaylistPickerForSelectedSongs) {
                ViewThatFits(in: .horizontal) {
                    Label(L10n.addToPlaylist, systemImage: AppSymbol.playlistAdd)
                        .lineLimit(1)
                        .fixedSize()
                    Image(systemName: AppSymbol.playlistAdd)
                        .frame(width: 40, height: 40)
                }
                .font(.subheadline.weight(.semibold))
            }
            .disabled(orderedSelectedSongs.isEmpty)
            .accessibilityLabel(L10n.addToPlaylist)
            .accessibilityIdentifier("library.category.selectionAddToPlaylist")

            if player.settings.swipeToPlayNext {
                selectionQueueButton(label: L10n.playNext, symbol: AppSymbol.playNext,
                                     identifier: "library.category.selectionQueuePreferred", isEnabled: !orderedSelectedSongs.isEmpty) {
                    queueSelectedSongs(playNext: true)
                }
                selectionQueueButton(label: L10n.addToQueue, symbol: AppSymbol.addToQueue,
                                     identifier: "library.category.selectionQueueAlternate", isEnabled: !orderedSelectedSongs.isEmpty) {
                    queueSelectedSongs(playNext: false)
                }
            } else {
                selectionQueueButton(label: L10n.addToQueue, symbol: AppSymbol.addToQueue,
                                     identifier: "library.category.selectionQueuePreferred", isEnabled: !orderedSelectedSongs.isEmpty) {
                    queueSelectedSongs(playNext: false)
                }
                selectionQueueButton(label: L10n.playNext, symbol: AppSymbol.playNext,
                                     identifier: "library.category.selectionQueueAlternate", isEnabled: !orderedSelectedSongs.isEmpty) {
                    queueSelectedSongs(playNext: true)
                }
            }

            Button(L10n.clear) {
                withAnimation { selectedSongIDs.removeAll() }
            }
            .font(.subheadline.weight(.semibold))
            .disabled(orderedSelectedSongs.isEmpty)
            .accessibilityIdentifier("library.category.selectionClear")

            Button(L10n.cancel, action: cancelSongSelection)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("library.category.selectionCancel")

            Button(action: downloadSelectedSongs) {
                Label(L10n.download, systemImage: AppSymbol.download)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .disabled(orderedSelectedSongs.isEmpty)
            .accessibilityIdentifier("library.category.selectionDownload")
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background { LibraryGlassSurface(shape: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true) }
        .padding(.horizontal, AppTheme.gutter)
    }

    private var downloadedSongSelectionBar: some View {
        HStack(spacing: 10) {
            Text("\(orderedSelectedDownloadedSongs.count) \(L10n.selected)")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("library.category.downloadedSelectionCount")

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedDownloadedSongIDs = LibrarySongSelection.selectingVisibleSongs(
                        filteredSongs,
                        selectedIDs: selectedDownloadedSongIDs
                    )
                }
            } label: {
                Image(systemName: AppSymbol.check)
                    .fontWeight(.semibold)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .disabled(filteredSongs.isEmpty || allVisibleDownloadedSongsSelected)
            .accessibilityLabel(L10n.selectAll)
            .accessibilityIdentifier("library.category.downloadedSelectAll")

            Button(L10n.clear) {
                withAnimation { selectedDownloadedSongIDs.removeAll() }
            }
            .font(.subheadline.weight(.semibold))
            .disabled(orderedSelectedDownloadedSongs.isEmpty)
            .accessibilityIdentifier("library.category.downloadedSelectionClear")

            Button(L10n.cancel, action: cancelDownloadedSongSelection)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("library.category.downloadedSelectionCancel")

            Button {
                isConfirmingDownloadedSongRemoval = true
            } label: {
                Label(L10n.delete, systemImage: "trash")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .tint(.red)
            .disabled(orderedSelectedDownloadedSongs.isEmpty)
            .accessibilityIdentifier("library.category.downloadedSelectionDelete")
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background { LibraryGlassSurface(shape: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true) }
        .padding(.horizontal, AppTheme.gutter)
    }

    private var albumSelectionBar: some View {
        HStack(spacing: 10) {
            Text("\(orderedSelectedAlbums.count) \(L10n.selected)")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("library.category.albumSelectionCount")

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedAlbumIDs = LibraryAlbumSelection.selectingVisibleAlbums(
                        visibleAlbumIDs,
                        selectedIDs: selectedAlbumIDs
                    )
                }
            } label: {
                Image(systemName: AppSymbol.check)
                    .fontWeight(.semibold)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .disabled(visibleAlbumIDs.isEmpty || allVisibleAlbumsSelected)
            .accessibilityLabel(L10n.selectAll)
            .accessibilityIdentifier("library.category.albumSelectAll")

            Button(action: presentPlaylistPickerForSelectedAlbums) {
                ViewThatFits(in: .horizontal) {
                    Label(L10n.addToPlaylist, systemImage: AppSymbol.playlistAdd)
                        .lineLimit(1)
                        .fixedSize()
                    Image(systemName: AppSymbol.playlistAdd)
                        .frame(width: 40, height: 40)
                }
                .font(.subheadline.weight(.semibold))
            }
            .disabled(orderedSelectedAlbums.isEmpty)
            .accessibilityLabel(L10n.addToPlaylist)
            .accessibilityIdentifier("library.category.albumSelectionAddToPlaylist")

            if player.settings.swipeToPlayNext {
                selectionQueueButton(label: L10n.playNext, symbol: AppSymbol.playNext,
                                     identifier: "library.category.selectionQueuePreferred", isEnabled: !orderedSelectedAlbums.isEmpty) {
                    queueSelectedAlbums(playNext: true)
                }
                selectionQueueButton(label: L10n.addToQueue, symbol: AppSymbol.addToQueue,
                                     identifier: "library.category.selectionQueueAlternate", isEnabled: !orderedSelectedAlbums.isEmpty) {
                    queueSelectedAlbums(playNext: false)
                }
            } else {
                selectionQueueButton(label: L10n.addToQueue, symbol: AppSymbol.addToQueue,
                                     identifier: "library.category.selectionQueuePreferred", isEnabled: !orderedSelectedAlbums.isEmpty) {
                    queueSelectedAlbums(playNext: false)
                }
                selectionQueueButton(label: L10n.playNext, symbol: AppSymbol.playNext,
                                     identifier: "library.category.selectionQueueAlternate", isEnabled: !orderedSelectedAlbums.isEmpty) {
                    queueSelectedAlbums(playNext: true)
                }
            }

            Button(L10n.clear) {
                withAnimation { selectedAlbumIDs.removeAll() }
            }
            .font(.subheadline.weight(.semibold))
            .disabled(orderedSelectedAlbums.isEmpty)
            .accessibilityIdentifier("library.category.albumSelectionClear")

            Button(L10n.cancel, action: cancelAlbumSelection)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("library.category.albumSelectionCancel")

            Button(action: removeDownloadedTracksFromSelectedAlbums) {
                ViewThatFits(in: .horizontal) {
                    Label("Remove Downloads", systemImage: "trash")
                        .lineLimit(1)
                        .fixedSize()
                    Image(systemName: "trash")
                        .frame(width: 40, height: 40)
                }
                .font(.subheadline.weight(.semibold))
            }
            .tint(.red)
            .disabled(orderedSelectedAlbums.isEmpty)
            .accessibilityLabel("Remove Downloaded Tracks")
            .accessibilityIdentifier("library.category.albumSelectionRemoveDownloads")

            Button(action: downloadSelectedAlbums) {
                Label(L10n.download, systemImage: AppSymbol.download)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .disabled(orderedSelectedAlbums.isEmpty)
            .accessibilityIdentifier("library.category.albumSelectionDownload")
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background { LibraryGlassSurface(shape: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true) }
        .padding(.horizontal, AppTheme.gutter)
    }

    private var playlistSelectionBar: some View {
        HStack(spacing: 10) {
            Text("\(orderedSelectedPlaylists.count) \(L10n.selected)")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("library.category.playlistSelectionCount")

            Button(L10n.clear) {
                withAnimation { selectedPlaylistIDs.removeAll() }
            }
            .font(.subheadline.weight(.semibold))
            .disabled(orderedSelectedPlaylists.isEmpty)
            .accessibilityIdentifier("library.category.playlistSelectionClear")

            Button(L10n.cancel, action: cancelPlaylistSelection)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("library.category.playlistSelectionCancel")

            Button(action: downloadSelectedPlaylists) {
                Label(L10n.download, systemImage: AppSymbol.download)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .disabled(orderedSelectedPlaylists.isEmpty)
            .accessibilityIdentifier("library.category.playlistSelectionDownload")
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background { LibraryGlassSurface(shape: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true) }
        .padding(.horizontal, AppTheme.gutter)
    }

    private var libraryDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
            .frame(height: 0.5)
            .padding(.leading, CollectionsMetrics.rowDividerInset)
            .accessibilityHidden(true)
    }

    private func toggleSongSelection(_ song: Song) {
        guard isSelectingSongs else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            if selectedSongIDs.contains(song.videoId) {
                selectedSongIDs.remove(song.videoId)
            } else {
                selectedSongIDs.insert(song.videoId)
            }
        }
    }

    private func cancelSongSelection() {
        withAnimation(.easeInOut(duration: 0.2)) {
            isSelectingSongs = false
            selectedSongIDs.removeAll()
        }
    }

    private func toggleDownloadedSongSelection(_ song: Song) {
        guard isSelectingDownloadedSongs else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            if selectedDownloadedSongIDs.contains(song.videoId) {
                selectedDownloadedSongIDs.remove(song.videoId)
            } else {
                selectedDownloadedSongIDs.insert(song.videoId)
            }
        }
    }

    private func cancelDownloadedSongSelection() {
        withAnimation(.easeInOut(duration: 0.2)) {
            isSelectingDownloadedSongs = false
            selectedDownloadedSongIDs.removeAll()
        }
    }

    private func toggleAlbumSelection(_ item: ShelfItem) {
        guard isSelectingAlbums, let browseId = item.browseId else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            if selectedAlbumIDs.contains(browseId) {
                selectedAlbumIDs.remove(browseId)
            } else {
                selectedAlbumIDs.insert(browseId)
            }
        }
    }

    private func cancelAlbumSelection() {
        withAnimation(.easeInOut(duration: 0.2)) {
            isSelectingAlbums = false
            selectedAlbumIDs.removeAll()
        }
    }

    private func togglePlaylistSelection(_ item: ShelfItem) {
        guard isSelectingPlaylists, !isDevicePlaylist(item), let browseId = item.browseId else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            if selectedPlaylistIDs.contains(browseId) {
                selectedPlaylistIDs.remove(browseId)
            } else {
                selectedPlaylistIDs.insert(browseId)
            }
        }
    }

    private func cancelPlaylistSelection() {
        withAnimation(.easeInOut(duration: 0.2)) {
            isSelectingPlaylists = false
            selectedPlaylistIDs.removeAll()
        }
    }

    private func isDevicePlaylist(_ item: ShelfItem) -> Bool {
        guard let browseId = item.browseId else { return false }
        return store.devicePlaylists.playlist(browseId) != nil
    }

    private func downloadSelectedAlbums() {
        let albums = orderedSelectedAlbums
        guard !albums.isEmpty else { return }
        cancelAlbumSelection()
        Task {
            for item in albums {
                guard let browse = item.asBrowseItem(fallback: .album), browse.type == .album else { continue }
                if case .success(let songs) = await store.songs(for: browse, known: []) {
                    store.downloadAll(songs, item: browse)
                }
                guard !Task.isCancelled else { return }
            }
        }
    }

    private func hasMissingAlbumTracks(for item: ShelfItem, downloadedIDs: Set<String>) -> Bool {
        guard let browseId = item.browseId, let trackIDs = albumTrackIDs[browseId] else { return false }
        return LibraryAlbumDownloadSelection.hasMissingTracks(trackIDs, downloadedIDs: downloadedIDs)
    }

    private func downloadMissingAlbumTracks(_ item: ShelfItem) {
        guard let browse = item.asBrowseItem(fallback: .album), browse.type == .album else { return }
        Task {
            switch await store.songs(for: browse, known: []) {
            case .success(let songs):
                guard !Task.isCancelled else { return }
                let downloadedIDs = Set(model.downloadLibrary.records.values
                    .filter { $0.origin == .download }
                    .map(\.videoId))
                let missingSongs = LibraryAlbumDownloadSelection.missingTracks(from: songs, downloadedIDs: downloadedIDs)
                guard !missingSongs.isEmpty else { return }
                store.downloadAll(missingSongs, item: browse)
            case .failure(let error):
                store.notify(error.text, AppSymbol.error)
            }
        }
    }

    private func removeDownloadedTracksFromSelectedAlbums() {
        let albums = orderedSelectedAlbums
        guard !albums.isEmpty else { return }
        cancelAlbumSelection()
        Task {
            let downloadedSongs = await model.downloadLibrary.listSongs(includeImported: false)
            let downloadedByID = Dictionary(downloadedSongs.map { ($0.videoId, $0) }, uniquingKeysWith: { first, _ in first })
            var trackIDs: [String] = []
            var seenTrackIDs = Set<String>()

            for item in albums {
                guard !Task.isCancelled,
                      let browse = item.asBrowseItem(fallback: .album), browse.type == .album else { continue }
                var albumSongs = model.downloadLibrary.collections[browse.browseId]?.videoIds.compactMap { downloadedByID[$0] } ?? []
                if case .success(let resolvedSongs) = await store.songs(for: browse, known: []) {
                    let knownIDs = Set(albumSongs.map(\.videoId))
                    albumSongs += resolvedSongs.filter { downloadedByID[$0.videoId] != nil && !knownIDs.contains($0.videoId) }
                }
                for song in albumSongs where seenTrackIDs.insert(song.videoId).inserted {
                    trackIDs.append(song.videoId)
                }
            }

            guard !Task.isCancelled else { return }
            if !trackIDs.isEmpty { model.downloadLibrary.delete(trackIDs) }
            await loadDownloadedSongs()
            await refreshDownloadedBrowseFilter()
        }
    }

    private func presentPlaylistPickerForSelectedAlbums() {
        let albums = orderedSelectedAlbums
        guard !albums.isEmpty else { return }
        Task {
            var songs: [Song] = []
            for item in albums {
                guard !Task.isCancelled,
                      let browse = item.asBrowseItem(fallback: .album), browse.type == .album else { continue }
                if case .success(let found) = await store.songs(for: browse, known: []) {
                    songs += found
                }
            }
            guard !Task.isCancelled, !songs.isEmpty else { return }
            router.present(.playlistPicker(songs))
        }
    }

    private func queueSelectedAlbums(playNext: Bool) {
        let albums = orderedSelectedAlbums
        guard !albums.isEmpty else { return }
        cancelAlbumSelection()
        Task {
            var songs: [Song] = []
            for item in albums {
                guard !Task.isCancelled,
                      let browse = item.asBrowseItem(fallback: .album), browse.type == .album else { continue }
                if case .success(let found) = await store.songs(for: browse, known: []) {
                    songs += found
                }
            }
            guard !Task.isCancelled, !songs.isEmpty else { return }
            if playNext { player.playNext(songs) }
            else { player.addToQueue(songs) }
        }
    }

    private func downloadSelectedPlaylists() {
        let playlists = orderedSelectedPlaylists
        guard !playlists.isEmpty else { return }
        cancelPlaylistSelection()
        Task {
            for item in playlists {
                guard !Task.isCancelled,
                      let browse = item.asBrowseItem(fallback: .playlist), browse.type == .playlist,
                      store.devicePlaylists.playlist(browse.browseId) == nil else { continue }
                if case .success(let songs) = await store.songs(for: browse, known: []) {
                    store.downloadAll(songs, item: browse)
                }
                guard !Task.isCancelled else { return }
            }
        }
    }

    private func presentPlaylistPickerForSelectedSongs() {
        let songs = orderedSelectedSongs
        guard !songs.isEmpty else { return }
        router.present(.playlistPicker(songs))
    }

    private func selectionQueueButton(
        label: String,
        symbol: String,
        identifier: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                Label(label, systemImage: symbol)
                    .lineLimit(1)
                    .fixedSize()
                Image(systemName: symbol)
                    .frame(width: 40, height: 40)
            }
            .font(.subheadline.weight(.semibold))
        }
        .disabled(!isEnabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private func queueSelectedSongs(playNext: Bool) {
        let songs = orderedSelectedSongs
        guard !songs.isEmpty else { return }
        if playNext { player.playNext(songs) }
        else { player.addToQueue(songs) }
        cancelSongSelection()
    }

    private func downloadSelectedSongs() {
        let songs = orderedSelectedSongs
        guard !songs.isEmpty else { return }
        store.enqueueDownloads(songs, nil)
        cancelSongSelection()
    }

    private func deleteSelectedDownloadedSongs() {
        let songs = orderedSelectedDownloadedSongs
        guard !songs.isEmpty else { return }
        let deletion = model.downloadLibrary.delete(songs.map(\.videoId))
        let fileCount = deletion.deletedFiles
        let fileLabel = fileCount == 1 ? "file" : "files"
        let storage = DownloadStorageUsage.formatted(deletion.freedBytes)
        withAnimation(.easeInOut(duration: 0.2)) {
            storageReclaimedNotice = LibraryStorageReclaimedNotice(
                message: "\(fileCount) \(fileLabel) removed · \(storage) freed"
            )
        }
        cancelDownloadedSongSelection()
        Task { await loadDownloadedSongs() }
    }

    private func open(_ item: ShelfItem) {
        guard let browse = item.asBrowseItem(fallback: category.fallbackBrowseType) else { return }
        model.router.open(AppRoute.item(browse))
    }

    private func startPlayback(shuffle: Bool) {
        if isSongCategory {
            let songs = filteredSongs
            guard !songs.isEmpty else { return }
            if shuffle { player.shufflePlay(songs, source: source) }
            else { player.play(songs, startAt: 0, source: source) }
            return
        }

        let items = filteredBrowseItems
        guard !items.isEmpty else { return }
        Task {
            var songs: [Song] = []
            for item in items {
                guard let browse = item.asBrowseItem(fallback: category.fallbackBrowseType) else { continue }
                if case .success(let found) = await store.songs(for: browse, known: []) { songs += found }
                guard !Task.isCancelled else { return }
            }
            guard !songs.isEmpty else { return }
            if shuffle { player.shufflePlay(songs, source: source) }
            else { player.play(songs, startAt: 0, source: source) }
        }
    }

    private func loadDownloadedSongs() async {
        isLoadingDownloads = true
        let songs = await model.downloadLibrary.listSongs(includeImported: false)
        guard !Task.isCancelled else { return }
        downloadedSongs = songs
        isLoadingDownloads = false
    }

    private func refreshAlbumTrackIDs() async {
        guard category == .albums else {
            albumTrackIDs = [:]
            isLoadingAlbumTrackIDs = false
            return
        }
        isLoadingAlbumTrackIDs = true
        albumTrackIDs = [:]
        var resolved: [String: [String]] = [:]
        for item in browseItems {
            guard !Task.isCancelled,
                  let browseId = item.browseId,
                  let browse = item.asBrowseItem(fallback: .album),
                  browse.type == .album else { continue }
            if case .success(let songs) = await store.songs(for: browse, known: []) {
                guard !Task.isCancelled else { return }
                resolved[browseId] = songs.map(\.videoId)
            }
        }
        guard !Task.isCancelled else { return }
        albumTrackIDs = resolved
        isLoadingAlbumTrackIDs = false
    }

    private func downloadedTrackCount(for item: ShelfItem, downloadedIDs: Set<String>) -> Int? {
        guard category == .albums,
              let browseId = item.browseId,
              let trackIDs = albumTrackIDs[browseId] else { return nil }
        return Set(trackIDs).intersection(downloadedIDs).count
    }

    private func albumDownloadProgress(
        for item: ShelfItem,
        downloadedIDs: Set<String>,
        activeDownloads: [String: DownloadState]
    ) -> LibraryAlbumDownloadProgress? {
        guard category == .albums,
              let browseId = item.browseId,
              let trackIDs = albumTrackIDs[browseId] else { return nil }
        return LibraryAlbumDownloadProgress.current(
            trackIDs: trackIDs,
            downloadedIDs: downloadedIDs,
            activeDownloads: activeDownloads
        )
    }

    private func refreshDownloadedBrowseFilter() async {
        guard downloadedOnly && !isSongCategory else {
            downloadedBrowseIDs = []
            isLoadingDownloadedFilter = false
            return
        }
        isLoadingDownloadedFilter = true
        var matchingIDs = Set<String>()
        for item in browseItems {
            guard let browseId = item.browseId else { continue }
            if let recordID = store.service.downloadRecordId(for: browseId) {
                if category != .albums || !model.downloadLibrary.collectionSongs(recordID).isEmpty {
                    matchingIDs.insert(browseId)
                    continue
                }
            }
            guard let browse = item.asBrowseItem(fallback: category.fallbackBrowseType) else { continue }
            if case .success(let songs) = await store.songs(for: browse, known: []),
               songs.contains(where: { model.downloadLibrary.isDownloaded($0.videoId) }) {
                matchingIDs.insert(browseId)
            }
            guard !Task.isCancelled else { return }
        }
        downloadedBrowseIDs = matchingIDs
        isLoadingDownloadedFilter = false
    }
}

private struct LibraryStorageReclaimedNotice: Identifiable {
    let id = UUID()
    let message: String
}

private struct LibraryCategoryBrowseRow: View {
    let item: ShelfItem
    let category: LibraryCategory
    var selectionMode = false
    var isSelected = false
    var downloadedTrackCount: Int? = nil
    var downloadProgress: LibraryAlbumDownloadProgress? = nil
    var onSelect: (() -> Void)?
    let action: () -> Void

    var body: some View {
        Button {
            if selectionMode { onSelect?() } else { action() }
        } label: {
            HStack(spacing: 14) {
                if selectionMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.7))
                        .frame(width: 24)
                        .accessibilityHidden(true)
                }
                ArtworkImage(item.thumbnailUrl, pixels: ArtworkSize.row, cornerRadius: 0)
                    .frame(width: 56, height: 56)
                    .clipShape(category == .artists ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 12, style: .continuous)))
                    .background(Color.white.opacity(0.08), in: category == .artists ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 12, style: .continuous)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                    if let downloadProgress {
                        Label("\(downloadProgress.completed) / \(L10n.trackCountPlural(downloadProgress.total))", systemImage: AppSymbol.downloaded)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    } else if let downloadedTrackCount {
                        Label(L10n.trackCountPlural(downloadedTrackCount), systemImage: AppSymbol.downloaded)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !selectionMode {
                    Image(systemName: AppSymbol.chevronRight)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .padding(.horizontal, CollectionsMetrics.gutter)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(selectionMode && isSelected ? L10n.selected : "")
        .accessibilityAddTraits(selectionMode && isSelected ? .isSelected : [])
        .accessibilityIdentifier("library.category.item")
    }
}

private struct LibraryCategoryGridCard: View {
    let item: ShelfItem
    let category: LibraryCategory
    var selectionMode = false
    var isSelected = false
    var downloadedTrackCount: Int? = nil
    var downloadProgress: LibraryAlbumDownloadProgress? = nil
    var onSelect: (() -> Void)?
    let action: () -> Void

    var body: some View {
        Button {
            if selectionMode { onSelect?() } else { action() }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ArtworkImage(item.thumbnailUrl, pixels: ArtworkSize.card, cornerRadius: 0)
                    .aspectRatio(1, contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .clipShape(category == .artists ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
                    .background(Color.white.opacity(0.08))
                    .overlay(alignment: .topTrailing) {
                        if selectionMode {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(.white)
                                .padding(5)
                                .background(.black.opacity(0.55), in: Circle())
                                .padding(8)
                        }
                    }
                Text(item.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(2)
                }
                if let downloadProgress {
                    Label("\(downloadProgress.completed) / \(L10n.trackCountPlural(downloadProgress.total))", systemImage: AppSymbol.downloaded)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                } else if let downloadedTrackCount {
                    Label(L10n.trackCountPlural(downloadedTrackCount), systemImage: AppSymbol.downloaded)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(selectionMode && isSelected ? L10n.selected : "")
        .accessibilityAddTraits(selectionMode && isSelected ? .isSelected : [])
        .accessibilityIdentifier("library.category.gridItem")
    }
}

private struct LibraryCategoryEmptyState: View {
    let category: LibraryCategory

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: category.symbol)
                .font(.system(size: 48, weight: .regular))
                .foregroundStyle(.white.opacity(0.42))
                .accessibilityHidden(true)
            Text(category.emptyMessage)
                .font(.body)
                .foregroundStyle(.white.opacity(0.58))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 310)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 28)
        .accessibilityIdentifier("library.category.empty")
    }
}

struct LibrarySearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: AppSymbol.search)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .font(.body)
                .foregroundStyle(.white)
                .tint(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("library.searchField")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.clearSearch)
            }
        }
        .padding(.horizontal, 13)
        .frame(height: 44)
        .background { LibraryGlassSurface(shape: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true) }
    }
}

struct LibraryCategoryEditor: View {
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var configuration: LibraryCategoryConfiguration

    init(serialized: String, onSave: @escaping (String) -> Void) {
        self.onSave = onSave
        _configuration = State(initialValue: LibraryCategoryConfiguration(serialized: serialized))
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(configuration.order) { category in
                    Toggle(category.title, isOn: Binding(
                        get: { configuration.visible.contains(category) },
                        set: { configuration.setVisible($0, for: category) }
                    ))
                    .tint(.accentColor)
                    .listRowBackground(Color.black)
                    .accessibilityIdentifier("library.category.visibility.\(category.rawValue)")
                }
                .onMove { configuration.move(from: $0, to: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .navigationTitle("Edit Categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L10n.cancel) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.done) {
                        onSave(configuration.serialized)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
    }
}
