import BitChordCore
import Downloads
import SwiftUI
import XCTest
@testable import BitChord

/// PORTING §2.6 "Download songs, albums and playlists": the queue with progress, cancel and retry,
/// as the manager sheet and the top-bar indicator show it.
@MainActor
final class DownloadManagerTests: XCTestCase {
    private func batch(_ session: DownloadSession) -> [Song] {
        let songs = (1...4).map { DownloadsFixtures.song("v\($0)", "Track \($0)", album: "Discovery") }
        for song in songs { session.queued(song, from: "Discovery") }
        session.done("v1")
        session.running("v2", fraction: 0.5)
        session.failed("v3", reason: "Network error")
        return songs
    }

    func testTheSummaryCountsWhatIsWaitingDoneAndFailed() {
        let session = DownloadSession()
        XCTAssertEqual(DownloadManagerSummary.text(for: session.state), L10n.nothingDownloading)
        _ = batch(session)
        XCTAssertEqual(DownloadManagerSummary.text(for: session.state),
                       [L10n.downloadWaitingCount(2), L10n.downloadDoneCount(1), L10n.downloadFailedCount(1)].joined(separator: " · "))
        session.done("v2")
        session.done("v4")
        XCTAssertEqual(DownloadManagerSummary.text(for: session.state),
                       [L10n.downloadDoneCount(3), L10n.downloadFailedCount(1)].joined(separator: " · "))
        session.done("v3")
        XCTAssertEqual(DownloadManagerSummary.text(for: session.state), L10n.allSongsDownloaded(4))

        XCTAssertEqual(DownloadManagerSummary.status(of: .running(fraction: 0)), L10n.starting)
        XCTAssertEqual(DownloadManagerSummary.status(of: .running(fraction: 0.42)), L10n.downloadingProgress(42))
        XCTAssertEqual(DownloadManagerSummary.status(of: .failed(reason: "Nope")), "Nope")

        // A queued row on a queue holding for Wi-Fi says why it is sitting still, not a "Queued"
        // that reads as stalled (Android says it in the tap's toast, the row carries it).
        XCTAssertEqual(DownloadManagerSummary.status(of: .queued), L10n.queued)
        XCTAssertEqual(DownloadManagerSummary.status(of: .queued, waitingForWiFi: true), wifiOnlyWaitingMessage)
        XCTAssertEqual(DownloadNotice.queuedRowLabel(waitingForWiFi: true), wifiOnlyWaitingMessage,
                       "the song menu's held row says it too (one label for both sheets)")
        XCTAssertEqual(DownloadManagerSummary.status(of: .running(fraction: 0.4), waitingForWiFi: true),
                       L10n.downloadingProgress(40), "a running row keeps its percentage")

        // The sheet's rows read the same flag the song menu's row does (the service is the seam).
        let fakeService = FakeDownloadsService(library: makeTestDownloadLibrary(self))
        XCTAssertEqual(DownloadManagerSummary.status(of: .queued, waitingForWiFi: fakeService.isWaitingForWiFi), L10n.queued)
        fakeService.isWaitingForWiFi = true
        XCTAssertEqual(DownloadManagerSummary.status(of: .queued, waitingForWiFi: fakeService.isWaitingForWiFi),
                       wifiOnlyWaitingMessage)
    }

    func testRetryFailedRetriesOnlyFailedTracksInOriginalOrder() async throws {
        let service = FakeDownloadsService(library: makeTestDownloadLibrary(self))
        for index in 1...5 {
            service.session.queued(DownloadsFixtures.song("retry-\(index)", "Track \(index)", album: "Discovery"), from: "Discovery")
        }
        service.session.done("retry-1")
        service.session.running("retry-3", fraction: 0.4)
        let (model, _) = makeDownloadsTestModel(self, service: service)
        let controller = await host(
            DownloadManagerList(session: service.session, onCancel: { service.cancelDownload($0) },
                               onRetry: { service.retryDownload($0) }, onClose: {}),
            model: model, inNavigation: false
        )
        XCTAssertFalse(controller.view.renderedIdentifiers.contains("downloadManager.retryFailed"), "the action is absent without failures")

        service.session.failed("retry-2", reason: "First failure")
        service.session.failed("retry-4", reason: "Second failure")
        await waitUntil("Retry Failed appears when failures are present") {
            controller.view.renderedIdentifiers.contains("downloadManager.retryFailed")
        }
        let retry = await controller.view.control(identifier: "downloadManager.retryFailed", label: DownloadsText.retryFailed)
        XCTAssertTrue(try XCTUnwrap(retry).accessibilityActivate())

        XCTAssertEqual(service.retried, ["retry-2", "retry-4"], "failed tracks retry in queue order")
        XCTAssertEqual(service.session.item("retry-2")?.from, "Discovery")
        XCTAssertEqual(service.session.item("retry-4")?.from, "Discovery")
        XCTAssertEqual(service.session.item("retry-1")?.progress, .done, "completed tracks are untouched")
        XCTAssertEqual(service.session.item("retry-2")?.progress, .queued)
        XCTAssertEqual(service.session.item("retry-3")?.progress, .running(fraction: 0.4), "running tracks are untouched")
        XCTAssertEqual(service.session.item("retry-4")?.progress, .queued)
        XCTAssertEqual(service.session.item("retry-5")?.progress, .queued, "already queued tracks are untouched")
    }

    func testPendingRowsCanBeReorderedWithoutMovingOtherStates() {
        let service = FakeDownloadsService(library: makeTestDownloadLibrary(self))
        for id in ["done", "q1", "running", "q2", "failed", "q3"] {
            service.session.queued(DownloadsFixtures.song(id, "Track \(id)", album: "Discovery"))
        }
        service.session.done("done")
        service.session.running("running", fraction: 0.4)
        service.session.failed("failed", reason: "Network error")

        let pending = service.session.state.items.filter { $0.progress == .queued }.map(\.videoId)
        let reordered = DownloadManagerList.reorderedPendingIDs(pending, moving: "q1", onto: "q3")
        XCTAssertEqual(reordered, ["q2", "q3", "q1"])
        service.reorderPendingDownloads(reordered)

        let items = service.session.state.items.sorted { $0.sequence < $1.sequence }
        XCTAssertEqual(items.map(\.videoId), ["done", "q2", "running", "q3", "failed", "q1"])
        XCTAssertEqual(service.session.item("done")?.progress, .done)
        XCTAssertEqual(service.session.item("running")?.progress, .running(fraction: 0.4))
        XCTAssertEqual(service.session.item("failed")?.progress, .failed(reason: "Network error"))
    }

    func testBackgroundActivityContentTracksBatchProgressAndCurrentSong() throws {
        let session = DownloadSession()
        _ = batch(session)
        let ids = ["v4", "v3", "v2", "v1"]

        let halfway = try XCTUnwrap(DownloadProgressActivityContent.make(for: session.state, videoIDs: ids))
        XCTAssertEqual(halfway.finishedCount, 2, "completed and failed tracks both settle progress")
        XCTAssertEqual(halfway.failedCount, 1)
        XCTAssertEqual(halfway.totalCount, 4)
        XCTAssertEqual(halfway.progressPercent, 60)
        XCTAssertEqual(halfway.currentTrackTitle, "Track 2")
        XCTAssertEqual(halfway.currentTrackArtist, "Daft Punk")

        session.done("v2")
        let afterTrack = try XCTUnwrap(DownloadProgressActivityContent.make(for: session.state, videoIDs: ids))
        XCTAssertEqual(afterTrack.finishedCount, 3)
        XCTAssertEqual(afterTrack.progressPercent, 75)
        XCTAssertEqual(afterTrack.currentTrackTitle, "Track 4", "the activity advances to the next queued track")

        session.done("v4")
        let finished = try XCTUnwrap(DownloadProgressActivityContent.make(for: session.state, videoIDs: ids))
        XCTAssertEqual(finished.progressPercent, 100)
        XCTAssertEqual(finished.finishedCount, 4)
    }

    /// Render smoke test and the row actions: a running row cancels, a failed row retries, Cancel
    /// all stops only what is still going, and closing the sheet marks the batch seen.
    func testTheSheetListsTheBatchAndCancelsAndRetries() async throws {
        let service = FakeDownloadsService(library: makeTestDownloadLibrary(self))
        _ = batch(service.session)
        let (model, _) = makeDownloadsTestModel(self, service: service)

        let controller = await host(DownloadManagerSheet(), model: model, inNavigation: false, settle: 0.6)
        assertDrew(controller)
        let rows = service.session.state.items.sorted { $0.sequence < $1.sequence }
        XCTAssertEqual(rows.map(\.song.title), ["Track 1", "Track 2", "Track 3", "Track 4"], "newest ask last")
        XCTAssertEqual(DownloadManagerSummary.status(of: rows[2].progress), "Network error", "a failed row says why")

        // The row actions, as the sheet wires them.
        let failedRow = try XCTUnwrap(service.session.item("v3"))
        DownloadManagerRow(item: failedRow, onCancel: {}, onRetry: { service.retryDownload("v3") }).onRetry()
        XCTAssertEqual(service.retried, ["v3"])
        XCTAssertEqual(service.session.item("v3")?.progress, .queued, "retrying puts the row back in the queue")

        // Cancel all: only unsettled rows.
        let unsettled = service.session.state.items.filter { !$0.progress.settled }.map(\.videoId)
        unsettled.forEach(service.cancelDownload)
        XCTAssertEqual(Set(service.cancelled), ["v2", "v3", "v4"])
        XCTAssertEqual(service.session.state.items.map(\.videoId), ["v1"], "the finished row stays on the list")
        XCTAssertTrue(service.session.state.visible, "unseen until the sheet closes")
        service.session.markSeen()
        XCTAssertFalse(service.session.state.visible)
    }

    func testTheIndicatorShowsOnlyWhileThereIsABatchToReportOn() async {
        let service = FakeDownloadsService(library: makeTestDownloadLibrary(self))
        let (model, _) = makeDownloadsTestModel(self, service: service)
        XCTAssertFalse(service.session.state.visible)
        let empty = await host(DownloadBatchIndicator(state: service.session.state, action: {}), model: model, inNavigation: false)
        assertDrew(empty)

        _ = batch(service.session)
        XCTAssertTrue(service.session.state.visible)
        XCTAssertTrue(service.session.state.busy)
        let busy = await host(DownloadBatchIndicator(state: service.session.state, action: {}), model: model, inNavigation: false)
        assertDrew(busy)
        // Settled and looked at: the indicator goes.
        for id in ["v2", "v3", "v4"] { service.session.done(id) }
        XCTAssertTrue(service.session.state.visible, "a finished batch waits to be seen")
        service.session.markSeen()
        XCTAssertFalse(service.session.state.visible)
    }
}
