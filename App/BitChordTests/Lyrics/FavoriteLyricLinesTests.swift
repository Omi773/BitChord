import BitChordCore
import Lyrics
import XCTest
@testable import BitChord

@MainActor
final class FavoriteLyricLinesTests: XCTestCase {
    func testSavedLinePersistsSongIdentityTextAndTimingAndCanBeRemoved() throws {
        let suite = "FavoriteLyricLinesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FavoriteLyricLinesStore(defaults: defaults)
        let song = Song(videoId: "favorite-song", title: "Favorite song", artist: "Artist")
        let line = LyricLine(timeMs: 12_345, text: "A line worth keeping")

        store.toggleFavoriteLine(song: song, line: line)
        XCTAssertEqual(store.lines.count, 1)
        XCTAssertTrue(store.contains(songId: song.videoId, timeMs: 12_345, text: line.text))

        let relaunched = FavoriteLyricLinesStore(defaults: defaults)
        XCTAssertEqual(relaunched.lines.first?.song.videoId, song.videoId)
        XCTAssertEqual(relaunched.lines.first?.text, line.text)
        XCTAssertEqual(relaunched.lines.first?.timeMs, 12_345)
        relaunched.remove(try XCTUnwrap(relaunched.lines.first))
        XCTAssertTrue(FavoriteLyricLinesStore(defaults: defaults).lines.isEmpty)
    }

    func testUntimedLinesSaveWithoutInventingATimestamp() {
        let suite = "FavoriteLyricLinesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FavoriteLyricLinesStore(defaults: defaults)
        store.toggleFavoriteLine(song: Song(videoId: "untimed-song", title: "Untimed song", artist: "Artist"), line: LyricLine(timeMs: 0, text: "Plain lyric"))
        XCTAssertNil(store.lines.first?.timeMs)
    }
}
