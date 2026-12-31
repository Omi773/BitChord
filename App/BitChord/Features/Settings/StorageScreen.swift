import Downloads
import SwiftUI

/// The current space used by downloads, imports and artwork, with the largest downloaded albums first.
struct StorageScreen: View {
    @Environment(AppModel.self) private var app
    @State private var usage: DownloadStorageUsage?
    @State private var artworkCacheBytes: Int64 = 0
    @State private var artworkCacheClearEstimate: Int64 = 0
    @State private var artworkCacheFreedBytes: Int64?
    @State private var isConfirmingArtworkCacheClear = false
    @State private var albums: [LocalAlbumGroup] = []
    @State private var isRefreshing = false
    @State private var albumToDelete: LocalAlbumGroup?
    @State private var albumDeletionEstimate: Int64 = 0
    @State private var abandonedTransferBytes: Int64 = 0
    @State private var isConfirmingTransferCleanup = false

    private var refreshKey: StorageRefreshKey {
        StorageRefreshKey(fileRevision: app.downloadLibrary.fileRevision, session: app.downloads.session.state)
    }

    var body: some View {
        List {
            if let usage {
                Section {
                    VStack(spacing: 4) {
                        Text(DownloadStorageUsage.formatted(totalUsed(usage)))
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .accessibilityIdentifier("settings.storage.totalUsed.value")
                        Text(L10n.tr("storage_total_used"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings.storage.totalUsed")
                    NavigationLink(value: AppRoute.storageHistory) {
                        Label(L10n.tr("storage_history_title"), systemImage: "chart.xyaxis.line")
                    }
                    .accessibilityIdentifier("settings.storage.history")
                }

                Section {
                    StorageMetricRow(title: L10n.tr("storage_downloaded_audio"), bytes: usage.downloadedBytes,
                                     detail: L10n.songCountPlural(usage.downloadedCount), id: "downloadedAudio")
                    StorageMetricRow(title: L10n.tr("storage_imported_audio"), bytes: usage.importedBytes,
                                     detail: L10n.songCountPlural(usage.importedCount), id: "importedAudio")
                    StorageMetricRow(title: L10n.tr("storage_artwork"), bytes: usage.artworkBytes,
                                     id: "artwork")
                    StorageMetricRow(title: L10n.tr("storage_artwork_cache"), bytes: artworkCacheBytes,
                                     id: "artworkCache")
                    Button(action: requestArtworkCacheClear) {
                        Label(L10n.tr("storage_clear_artwork_cache"), systemImage: "trash")
                    }
                    .accessibilityIdentifier("settings.storage.clearArtworkCache")
                    if let artworkCacheFreedBytes {
                        Text(String(format: L10n.tr("storage_artwork_cache_cleared"), locale: LanguageBundle.locale,
                                    DownloadStorageUsage.formatted(artworkCacheFreedBytes)))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.storage.artworkCache.reclaimed")
                    }
                    StorageMetricRow(title: L10n.tr("storage_partial_transfers"), bytes: usage.partialBytes,
                                     id: "partialTransfers")
                    if abandonedTransferBytes > 0 {
                        Button(action: requestTransferCleanup) {
                            HStack {
                                Text(L10n.tr("storage_clean_abandoned_transfers"))
                                Spacer(minLength: 8)
                                Text(DownloadStorageUsage.formatted(abandonedTransferBytes))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .accessibilityIdentifier("settings.storage.cleanupAbandonedTransfers")
                    }
                    HStack {
                        Text(L10n.tr("storage_available_space"))
                        Spacer()
                        Text(usage.availableBytes.map(DownloadStorageUsage.formatted) ?? L10n.tr("storage_unavailable"))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .accessibilityIdentifier("settings.storage.availableSpace")
                } header: {
                    Text(L10n.tr("storage_breakdown"))
                }

                if !usage.downloadedFormats.isEmpty {
                    Section {
                        ForEach(usage.downloadedFormats) { format in
                            StorageMetricRow(title: format.format ?? L10n.tr("storage_unknown_format"),
                                             bytes: format.bytes, id: "format.\(format.id)")
                        }
                    } header: {
                        Text(L10n.tr("storage_downloaded_formats"))
                    }
                }

                Section {
                    if albums.isEmpty {
                        Text(L10n.tr("storage_no_downloaded_albums"))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("settings.storage.albums.empty")
                    } else {
                        ForEach(albums) { album in
                            StorageAlbumRow(album: album) { requestAlbumDeletion(album) }
                        }
                    }
                } header: {
                    Text(L10n.tr("storage_downloaded_albums"))
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .settingsGroupList()
        .navigationTitle(L10n.storage)
        .confirmationDialog(L10n.tr("storage_delete_album_title"), isPresented: isConfirmingAlbumDeletion, titleVisibility: .visible) {
            if let album = albumToDelete {
                Button(L10n.tr("storage_delete_album_action"), role: .destructive) {
                    albumToDelete = nil
                    Task { await removeAlbum(album) }
                }
                Button(L10n.cancel, role: .cancel) { albumToDelete = nil }
            }
        } message: {
            if let album = albumToDelete {
                Text(String(format: L10n.tr("storage_delete_album_confirmation"), locale: LanguageBundle.locale,
                            album.title, DownloadStorageUsage.formatted(albumDeletionEstimate)))
            }
        }
        .confirmationDialog(L10n.tr("storage_clean_abandoned_transfers_title"), isPresented: $isConfirmingTransferCleanup, titleVisibility: .visible) {
            Button(L10n.tr("storage_clean_abandoned_transfers"), role: .destructive) {
                Task { await cleanAbandonedTransfers() }
            }
            Button(L10n.cancel, role: .cancel) {}
        } message: {
            Text(String(format: L10n.tr("storage_clean_abandoned_transfers_confirmation"), locale: LanguageBundle.locale,
                        DownloadStorageUsage.formatted(abandonedTransferBytes)))
        }
        .confirmationDialog(L10n.tr("storage_clear_artwork_cache_title"), isPresented: $isConfirmingArtworkCacheClear, titleVisibility: .visible) {
            Button(L10n.tr("storage_clear_artwork_cache"), role: .destructive) {
                Task { await clearArtworkCache() }
            }
            Button(L10n.cancel, role: .cancel) {}
        } message: {
            Text(String(format: L10n.tr("storage_clear_artwork_cache_confirmation"), locale: LanguageBundle.locale,
                        DownloadStorageUsage.formatted(artworkCacheClearEstimate)))
        }
        .task(id: refreshKey) {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            await refresh()
        }
        // Artwork cache writes do not belong to the download library's observable record, and an
        // in-flight transfer grows its part file between progress events. A light poll covers both.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                await refresh()
            }
        }
    }

    private var isConfirmingAlbumDeletion: Binding<Bool> {
        Binding(
            get: { albumToDelete != nil },
            set: { if !$0 { albumToDelete = nil } }
        )
    }

    private func totalUsed(_ usage: DownloadStorageUsage) -> Int64 {
        usage.totalBytes + artworkCacheBytes
    }

    private func requestArtworkCacheClear() {
        artworkCacheClearEstimate = artworkCacheBytes
        artworkCacheFreedBytes = nil
        isConfirmingArtworkCacheClear = true
    }

    private func clearArtworkCache() async {
        artworkCacheFreedBytes = await SettingsStorage.clearImageCache(ArtworkImageCache.shared)
        while isRefreshing {
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
        }
        await refresh()
    }

    private func requestTransferCleanup() {
        abandonedTransferBytes = app.downloads.estimatedAbandonedTransferBytes()
        isConfirmingTransferCleanup = abandonedTransferBytes > 0
    }

    private func cleanAbandonedTransfers() async {
        app.downloads.cleanAbandonedTransfers()
        while isRefreshing {
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
        }
        await refresh()
    }

    private func requestAlbumDeletion(_ album: LocalAlbumGroup) {
        guard let estimate = app.downloadLibrary.estimatedBytesFreedByDeletingAlbum(key: album.key) else { return }
        albumDeletionEstimate = estimate
        albumToDelete = album
    }

    private func removeAlbum(_ album: LocalAlbumGroup) async {
        _ = app.downloadLibrary.deleteAlbum(key: album.key)
        while isRefreshing {
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
        }
        await refresh()
    }

    private func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let library = app.downloadLibrary
        async let measuredUsage = library.storageUsageAsync()
        async let cachedArtwork = Task.detached(priority: .utility) {
            ArtworkImageCache.shared.diskUsage()
        }.value
        let downloadedSongs = await library.listSongs(includeImported: false)
        let newUsage = await measuredUsage
        let newArtworkCacheBytes = await cachedArtwork
        let newAbandonedTransferBytes = app.downloads.estimatedAbandonedTransferBytes()
        let downloadedCollections = library.collectionsAmong(downloadedSongs)
        let newAlbums = LocalLibraryListing.albums(in: downloadedSongs, collections: downloadedCollections,
                                                    albumSort: .sizeDesc).filter { !$0.playlist }

        usage = newUsage
        artworkCacheBytes = newArtworkCacheBytes
        abandonedTransferBytes = newAbandonedTransferBytes
        albums = newAlbums
    }
}

private struct StorageMetricRow: View {
    let title: String
    let bytes: Int64
    var detail: String? = nil
    let id: String

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Text(DownloadStorageUsage.formatted(bytes))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.storage.\(id)")
    }
}

private struct StorageAlbumRow: View {
    let album: LocalAlbumGroup
    let onDelete: () -> Void

    private var bytes: Int64 {
        LocalLibraryListing.totalLocalFileSizeBytes(of: album.songs)
    }

    var body: some View {
        HStack(spacing: 12) {
            ArtworkImage(album.thumbnailUrl, pixels: 72)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(album.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text([album.artist, L10n.trackCountPlural(album.songs.count)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(DownloadStorageUsage.formatted(bytes))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .foregroundStyle(.red)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L10n.tr("storage_delete_album_action"))
            .accessibilityIdentifier("settings.storage.album.delete.\(album.key)")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.storage.album.\(album.key)")
    }
}

private struct StorageRefreshKey: Hashable {
    let fileRevision: Int
    let session: DownloadSession.State
}
