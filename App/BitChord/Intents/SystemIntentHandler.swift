import BitChordCore
import Foundation
import WidgetKit

/// The app's side of ``SystemIntentHandling``: the widget buttons and "play X", run against the
/// player. Registered by its Objective-C name so the Shared intents can find it without the widget
/// (which compiles the same intents) needing to know the app's types.
@objc(BitChordSystemIntentHandler)
final class SystemIntentHandler: NSObject, SystemIntentHandling {
    @MainActor
    static func perform(_ action: WidgetTransportAction) async {
        guard let model = SystemAppAccess.model() else { return }
        WidgetTransport.perform(action, player: model.player)
    }

    @MainActor
    static func play(request: String?) async -> SystemPlayOutcome {
        guard let model = SystemAppAccess.model() else { return .unavailable }
        return await VoicePlayback.play(request: request, player: model.player, router: model.router, search: VoicePlayback.searchSongs(model.repository))
    }
}

/// What a widget button does (MediaWidgetActions.execute).
@MainActor
enum WidgetTransport {
    static func perform(
        _ action: WidgetTransportAction,
        player: PlayerController,
        defaults: UserDefaults? = NowPlayingSnapshot.sharedDefaults,
        reloadWidgets: Bool = true
    ) {
        // No live or restored queue means the buttons have nothing to control.
        guard player.currentSong != nil else { return }
        switch action {
        case .togglePlayPause:
            // Follows playWhenReady, like the glyph: a tap during a stream's resolve pauses it.
            player.togglePlayPause()
        case .next:
            // Skipping while paused leaves you paused, here as everywhere else.
            _ = player.next()
        case .previous:
            _ = player.previous()
        case .like:
            // Optimistic, with the YouTube write behind it; the snapshot observer republishes.
            _ = player.toggleLike()
        case .shuffle:
            player.toggleShuffle()
        }
        publishCurrentSnapshot(of: player, to: defaults, reload: reloadWidgets)
    }

    /// The widget intent returns before the observer's next main-actor turn. Publish the queue's
    /// current item and transport state first, so a timeline reload cannot briefly draw stale data.
    private static func publishCurrentSnapshot(of player: PlayerController, to defaults: UserDefaults?, reload: Bool) {
        let previous = NowPlayingSnapshot.load(from: defaults)
        guard var snapshot = WidgetSnapshotObserver.snapshot(of: player) else {
            guard previous != nil else { return }
            NowPlayingSnapshot.clear(from: defaults)
            if reload { WidgetCenter.shared.reloadAllTimelines() }
            return
        }
        if previous?.videoId == snapshot.videoId {
            snapshot.artworkFileName = previous?.artworkFileName
        }
        snapshot.save(to: defaults)
        if reload { WidgetCenter.shared.reloadAllTimelines() }
    }
}
