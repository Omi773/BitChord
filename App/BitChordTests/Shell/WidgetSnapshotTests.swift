import BitChordCore
import PlaybackQueue
import XCTest
@testable import BitChord

/// The widget's now-playing snapshot in the App Group (PORTING.md "Home-screen widgets", app side).
@MainActor
final class WidgetSnapshotTests: XCTestCase {
    func testPlayingWritesWhatTheWidgetShows() async throws {
        let suite = "bitchord.shell.widget.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let harness = PlayerHarness(test: self)
        let observer = WidgetSnapshotObserver(player: harness.player, defaults: defaults, reloadsWidgets: false)
        harness.player.addObserver(observer)
        let songs = try (1...2).map { try harness.song("nnnnnnnnnn\($0)") }

        harness.player.play(songs, startAt: 0)
        await waitUntil("playing") { harness.engine.isPlaying }
        await waitUntil("the snapshot says playing") { NowPlayingSnapshot.load(from: defaults)?.isPlaying == true }

        var snapshot = try XCTUnwrap(NowPlayingSnapshot.load(from: defaults))
        XCTAssertEqual(snapshot.videoId, songs[0].videoId)
        XCTAssertEqual(snapshot.title, songs[0].title)
        XCTAssertTrue(snapshot.hasNext)
        XCTAssertFalse(snapshot.isLiked)

        harness.player.toggleLike()
        snapshot = try XCTUnwrap(NowPlayingSnapshot.load(from: defaults))
        XCTAssertTrue(snapshot.isLiked)

        harness.player.pause()
        await waitUntil("the snapshot says paused") { NowPlayingSnapshot.load(from: defaults)?.isPlaying == false }
    }

    func testTheSnapshotTracksRestartAvailabilityAndTheListenTogetherLock() async throws {
        let harness = PlayerHarness(test: self)
        let observer = WidgetSnapshotObserver(player: harness.player, defaults: nil, reloadsWidgets: false)
        harness.player.addObserver(observer)
        let songs = try ["widget-state-a", "widget-state-b"].map { try harness.song($0, seconds: 30) }
        harness.player.play(songs, startAt: 0)
        await waitUntil("the first track is playing") { harness.engine.isPlaying }
        await waitUntil("the widget snapshot is written") { observer.lastWritten?.videoId == songs[0].videoId }

        XCTAssertFalse(try XCTUnwrap(observer.lastWritten).canRestartCurrent)
        harness.player.pause()
        harness.player.seek(to: 10.5)
        await waitUntil("the widget enables Previous for restart") { observer.lastWritten?.canRestartCurrent == true }
        XCTAssertTrue(try XCTUnwrap(observer.lastWritten).hasNext)

        harness.queue.party = AutoplayPartyContext(code: "WIDGET", yourMemberId: "listener", members: [],
                                                   hostOnlyControl: true, controlsLocked: true)
        await waitUntil("the host lock reaches the widget snapshot") { observer.lastWritten?.controlsLocked == true }
        let lockedFace = WidgetFace(observer.lastWritten)
        XCTAssertFalse(lockedFace.previousEnabled)
        XCTAssertFalse(lockedFace.nextEnabled)

        harness.queue.party = .solo
        await waitUntil("the unlocked state reaches the widget snapshot") { observer.lastWritten?.controlsLocked == false }
        let unlockedFace = WidgetFace(observer.lastWritten)
        XCTAssertTrue(unlockedFace.previousEnabled)
        XCTAssertTrue(unlockedFace.nextEnabled)
        withExtendedLifetime(observer) {}
    }

    func testRestoredQueuePublishesItsPausedTrackAndSavedPositionToTheWidget() async throws {
        let defaultsName = "bitchord.shell.widget.restore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        addTeardownBlock { defaults.removePersistentDomain(forName: defaultsName) }
        let directory = makeTemporaryDirectory(self)
        let store = LastPlayedStore(store: JSONFileStore(directory: directory))
        let songs = (1...2).map { Song(videoId: "widget-restore-\($0)", title: "Restored \($0)", artist: "Artist", durationText: "0:30") }
        store.saveQueueImmediately(songs, index: 0, positionMs: 6_000)

        let relaunched = PlayerHarness(test: self, lastPlayed: LastPlayedStore(store: JSONFileStore(directory: directory)))
        for song in songs {
            relaunched.resolver.serve(song.videoId, from: try TestAudio.tone(seconds: 30, in: relaunched.directory, name: song.videoId))
        }
        let observer = WidgetSnapshotObserver(player: relaunched.player, defaults: defaults, reloadsWidgets: false)
        relaunched.player.addObserver(observer)

        XCTAssertTrue(relaunched.player.restore())
        await waitUntil("the restored widget snapshot is written") {
            guard let snapshot = NowPlayingSnapshot.load(from: defaults) else { return false }
            return snapshot.videoId == songs[0].videoId && !snapshot.isPlaying
                && abs(snapshot.positionMs - 6_000) < 100 && snapshot.hasNext
        }
        XCTAssertFalse(relaunched.engine.playWhenReady, "the restored track remains paused")
        withExtendedLifetime(observer) {}
    }

    func testTheSnapshotRoundTripsAndIgnoresAnUnknownVersion() throws {
        let suite = "bitchord.shell.widget.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        var snapshot = NowPlayingSnapshot(videoId: "v", title: "t", artist: "a", isPlaying: true, isLiked: false, shuffleEnabled: false,
                                          repeatMode: "OFF", hasNext: true, hasPrevious: false, canRestartCurrent: true,
                                          controlsLocked: true, positionMs: 1_000, durationMs: 200_000,
                                          updatedAt: Date(timeIntervalSince1970: 1_000))
        snapshot.save(to: defaults)
        XCTAssertEqual(NowPlayingSnapshot.load(from: defaults), snapshot)
        snapshot.version = 99
        snapshot.save(to: defaults)
        XCTAssertNil(NowPlayingSnapshot.load(from: defaults))
    }
}
