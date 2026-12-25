import BitChordCore
import XCTest
@testable import BitChord

@MainActor
final class SavedQueuesTests: XCTestCase {
    func testSaveRenameDeleteAndReloadPreserveTrackOrder() throws {
        let files = JSONFileStore(directory: makeTemporaryDirectory(self))
        let first = Song(videoId: "first", title: "First", artist: "Artist")
        let second = Song(videoId: "second", title: "Second", artist: "Artist")
        let store = SavedQueuesStore(files: files)

        let saved = try XCTUnwrap(store.save(name: "Evening", songs: [first, second]))
        XCTAssertEqual(store.queues.map(\.name), ["Evening"])
        XCTAssertEqual(store.queues.first?.songs.map(\.videoId), ["first", "second"])

        let reloaded = SavedQueuesStore(files: files)
        XCTAssertEqual(reloaded.queues.first?.songs.map(\.videoId), ["first", "second"])
        reloaded.rename(saved.id, to: "Late night")
        XCTAssertEqual(SavedQueuesStore(files: files).queues.first?.name, "Late night")
        reloaded.delete(saved.id)
        XCTAssertTrue(SavedQueuesStore(files: files).queues.isEmpty)
    }

    func testBlankNamesAndEmptyQueuesAreNotSaved() {
        let store = SavedQueuesStore(files: JSONFileStore(directory: makeTemporaryDirectory(self)))
        XCTAssertNil(store.save(name: "  ", songs: [Song(videoId: "a", title: "A", artist: "Artist")]))
        XCTAssertNil(store.save(name: "Empty", songs: []))
        XCTAssertTrue(store.queues.isEmpty)
    }
}
