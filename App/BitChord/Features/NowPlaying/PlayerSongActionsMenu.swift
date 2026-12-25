import BitChordCore
import Downloads
import InnerTube
import Playback
import PlaybackPolicy
import PlaybackQueue
import SwiftUI
import UIKit

/// The tap-triggered, system menu for the Now Playing More button. SwiftUI owns the menu surface,
/// placement and presentation animation so iOS can render its native Liquid Glass treatment.
struct PlayerSongActionsMenu: View {
    let song: Song
    let model: NowPlayingModel
    let symbol: String
    let accessibilityLabel: String

    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var app

    private var store: CollectionsStore { CollectionsStore.shared(for: app) }
    private var isOffline: Bool { song.localUri != nil }
    private var fromPlayer: Bool {
        app.router.nowPlaying.isPresented && player.currentSong?.videoId == song.videoId
    }
    private var canLike: Bool { store.service.isSignedIn && !isOffline }
    private var liked: Bool { player.likeStatus(of: song) == .like }
    private var shareURL: URL? {
        guard !isOffline, !song.videoId.isEmpty else { return nil }
        return DetailText.shareURL(videoId: song.videoId)
    }
    private var quality: PlayerQualityMenu.Row? {
        PlayerQualityMenu.row(
            for: song,
            openedFromPlayer: fromPlayer,
            currentItem: player.currentSong.map {
                PlayerQualityMenu.CurrentItem(mediaId: $0.videoId, playbackURI: nil)
            }
        )
    }
    private var offersVersion: Bool { fromPlayer && !player.isInParty && !isOffline }

    private var menuRows: [SongMenuRow] {
        var input = SongMenuModel.input(of: song, model: app, player: player)
        if fromPlayer { input.onEditablePlaylistPage = false }
        var rows = SongMenuModel.rows(input).filter { row in
            switch row {
            case .like, .share: return false
            default: return true
            }
        }
        // The player menu resolves missing YouTube links when the listener asks to open them.
        if fromPlayer {
            if SongMenuModel.nonEmpty(song.albumId) == nil, !rows.contains(.openAlbum) { rows.append(.openAlbum) }
            if SongMenuModel.nonEmpty(song.artistId) == nil, !rows.contains(.openArtist) { rows.append(.openArtist) }
        }
        return rows
    }

    var body: some View {
        Menu {
            if canLike || shareURL != nil {
                ControlGroup {
                    if canLike {
                        Button(action: toggleLike) {
                            Label(liked ? L10n.removeFromLiked : L10n.like,
                                  systemImage: liked ? "star.fill" : "star")
                        }
                    }
                    if let shareURL {
                        ShareLink(item: shareURL, subject: Text(song.title)) {
                            Label(L10n.share, systemImage: AppSymbol.share)
                        }
                    }
                }
                .controlGroupStyle(.palette)
            }

            if quality != nil || offersVersion { Divider() }
            if let quality { qualityButton(quality) }
            if offersVersion {
                Button {
                    Task { await player.switchVersion() }
                } label: {
                    Label(song.isVideo ? L10n.convertToAudio : L10n.convertToVideo,
                          systemImage: song.isVideo ? AppSymbol.musicNote : "video")
                }
            }

            ForEach(menuRows, id: \.self) { row in
                menuButton(for: row)
            }

            if fromPlayer {
                Divider()
                Button { model.sheet = .sleepTimer } label: {
                    Label(L10n.sleepTimer, systemImage: AppSymbol.sleepTimer)
                }
                Button { app.router.present(.lyricsOffset) } label: {
                    Label(L10n.lyricsOffset, systemImage: AppSymbol.tune)
                }
                Button(action: copyLog) {
                    Label(L10n.copyLog, systemImage: "ladybug")
                }
            }
        } label: {
            PlayerPlainGlyph(symbol: symbol)
        }
        .menuStyle(.automatic)
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier("nowPlaying.more")
    }

    @ViewBuilder
    private func qualityButton(_ row: PlayerQualityMenu.Row) -> some View {
        switch row {
        case .revertToOriginal:
            Button { player.revertToOriginal() } label: {
                Label(L10n.revertToOriginal, systemImage: "arrow.uturn.backward")
            }
        case .upgradeQuality(let enabled):
            Button { player.upgradeQuality() } label: {
                Label(L10n.upgradeQuality, systemImage: "sparkles")
            }
            .disabled(!enabled)
        }
    }

    @ViewBuilder
    private func menuButton(for row: SongMenuRow) -> some View {
        switch row {
        case .like(let isLiked):
            Button(action: toggleLike) {
                Label(row.label, systemImage: isLiked ? "star.fill" : "star")
            }
        case .dislike(let isDisliked):
            Button {
                let status = player.likeStatus(of: song)
                Haptics.shared.play(isDisliked ? .toggleOff : .toggleOn)
                let next = player.toggleDislike(song)
                Task { await store.ratingChanged(song.videoId, from: status, to: next) }
            } label: {
                Label(row.label, systemImage: isDisliked ? AppSymbol.dislikeFilled : AppSymbol.dislike)
            }
        case .addToPlaylist:
            Button { app.router.present(.playlistPicker([song])) } label: {
                Label(row.label, systemImage: AppSymbol.playlistAdd)
            }
        case .removeFromPlaylist:
            Button {
                guard let top = app.router.path(for: app.router.selectedTab).last,
                      case .playlist(let browseId, _) = top else { return }
                Task { await store.removeFromPlaylist(browseId, song: song) }
            } label: {
                Label(row.label, systemImage: "text.badge.minus")
            }
        case .download(let download):
            Button(action: performDownload) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(download.label)
                        if let value = download.value {
                            Text(value).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: download.symbol)
                }
            }
        case .startRadio:
            Button { Task { await player.startRadio(from: song) } } label: {
                Label(row.label, systemImage: AppSymbol.radio)
            }
        case .playNext:
            Button { _ = player.playNext([song]) } label: {
                Label(row.label, systemImage: AppSymbol.playNext)
            }
        case .addToQueue:
            Button { _ = player.addToQueue([song]) } label: {
                Label(row.label, systemImage: AppSymbol.addToQueue)
            }
        case .openAlbum:
            Button(action: openAlbum) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.openAlbum)
                        Text(song.albumName ?? song.title).font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: AppSymbol.album)
                }
            }
        case .openArtist:
            Button(action: openArtist) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.openArtist)
                        Text(song.artist).font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: AppSymbol.artist)
                }
            }
        case .songInfo:
            Button { app.router.present(.songInfo(song)) } label: {
                Label(row.label, systemImage: "info.circle")
            }
        case .share:
            if let shareURL {
                ShareLink(item: shareURL, subject: Text(song.title)) {
                    Label(row.label, systemImage: AppSymbol.share)
                }
            }
        }
    }

    private func toggleLike() {
        let status = player.likeStatus(of: song)
        Haptics.shared.play(status == .like ? .toggleOff : .toggleOn)
        let next = player.toggleLike(song)
        Task { await store.ratingChanged(song.videoId, from: status, to: next) }
    }

    private func performDownload() {
        switch store.service.downloadState(song.videoId) {
        case .queued, .running:
            store.service.cancelDownload(song.videoId)
        case .failed:
            store.download(song)
        case nil:
            if store.service.isDownloaded(song.videoId) {
                store.service.deleteDownload(song.videoId)
            } else {
                store.download(song)
            }
        }
    }

    private func openAlbum() {
        Task {
            var linkedSong: Song?
            if SongMenuModel.nonEmpty(song.albumId) == nil {
                linkedSong = try? await app.repository.trackLinks(videoId: song.videoId)
            }
            guard let albumId = SongMenuModel.nonEmpty(song.albumId) ?? SongMenuModel.nonEmpty(linkedSong?.albumId) else { return }
            app.router.nowPlaying.close()
            app.router.open(.album(browseId: albumId, seed: BrowseItem(
                browseId: albumId, title: song.albumName ?? song.title, subtitle: song.artist,
                thumbnailUrl: song.thumbnailUrl, type: .album
            )))
        }
    }

    private func openArtist() {
        Task {
            var linkedSong: Song?
            if SongMenuModel.nonEmpty(song.artistId) == nil {
                linkedSong = try? await app.repository.trackLinks(videoId: song.videoId)
            }
            guard let artistId = SongMenuModel.nonEmpty(song.artistId) ?? SongMenuModel.nonEmpty(linkedSong?.artistId) else { return }
            app.router.nowPlaying.close()
            app.router.open(.artist(browseId: artistId, seed: BrowseItem(
                browseId: artistId, title: song.artist, subtitle: L10n.artist,
                thumbnailUrl: nil, type: .artist
            )))
        }
    }

    private func copyLog() {
        let text = TrackLog.shared.forTrack(song)
        UIPasteboard.general.string = text
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        player.notice = QueueNotice(message: L10n.logCopiedLineCount(lines), symbol: nil)
    }
}
