import BitChordCore
import Downloads
import XCTest
@testable import BitChord

@MainActor
final class DownloadBatchNotificationTests: XCTestCase {
    @MainActor
    private final class Scheduler: DownloadBatchNotificationScheduling {
        private(set) var authorizationRequests = 0
        var authorizationGranted = true
        private(set) var summaries: [(completed: Int, failed: Int)] = []

        func requestAuthorization() async -> Bool {
            authorizationRequests += 1
            return authorizationGranted
        }

        func scheduleSummary(completed: Int, failed: Int) async {
            summaries.append((completed, failed))
        }
    }

    private func makeController(
        settings: AppSettings,
        scheduler: Scheduler,
        backgrounded: Bool = true
    ) -> (DownloadBatchNotificationController, Scheduler) {
        let controller = DownloadBatchNotificationController(
            settings: settings,
            scheduler: scheduler,
            isBackgrounded: backgrounded
        )
        return (controller, scheduler)
    }

    private func flushObservation() async {
        for _ in 0..<8 { await Task.yield() }
    }

    func testBackgroundBatchSummaryIncludesCompletedAndFailedCounts() async {
        let settings = makeTestSettings()
        settings.notifyWhenDownloadBatchFinishes = true
        let (controller, scheduler) = makeController(settings: settings, scheduler: Scheduler())
        let session = DownloadSession()
        controller.observe(session)

        session.queued(Song(videoId: "done", title: "Finished", artist: "Artist"))
        session.queued(Song(videoId: "failed", title: "Failed", artist: "Artist"))
        await flushObservation()
        session.done("done")
        await flushObservation()
        XCTAssertTrue(scheduler.summaries.isEmpty, "the batch is still busy")
        session.failed("failed", reason: "network")
        await flushObservation()

        XCTAssertEqual(scheduler.summaries.count, 1)
        XCTAssertEqual(scheduler.summaries.first?.completed, 1)
        XCTAssertEqual(scheduler.summaries.first?.failed, 1)
    }

    func testForegroundCompletionDoesNotNotifyButBackgroundCompletionDoes() async {
        let settings = makeTestSettings()
        settings.notifyWhenDownloadBatchFinishes = true
        let (controller, scheduler) = makeController(settings: settings, scheduler: Scheduler(), backgrounded: false)
        let session = DownloadSession()
        controller.observe(session)

        session.queued(Song(videoId: "foreground", title: "Foreground", artist: "Artist"))
        await flushObservation()
        session.done("foreground")
        await flushObservation()
        XCTAssertTrue(scheduler.summaries.isEmpty)

        controller.setBackgrounded(true)
        session.queued(Song(videoId: "background", title: "Background", artist: "Artist"))
        await flushObservation()
        session.done("background")
        await flushObservation()

        XCTAssertEqual(scheduler.summaries.count, 1)
        XCTAssertEqual(scheduler.summaries.first?.completed, 1)
        XCTAssertEqual(scheduler.summaries.first?.failed, 0)
    }

    func testCancellingEveryTrackSuppressesTheNotification() async {
        let settings = makeTestSettings()
        settings.notifyWhenDownloadBatchFinishes = true
        let (controller, scheduler) = makeController(settings: settings, scheduler: Scheduler())
        let session = DownloadSession()
        controller.observe(session)

        session.queued(Song(videoId: "cancelled", title: "Cancelled", artist: "Artist"))
        await flushObservation()
        session.forget("cancelled")
        await flushObservation()

        XCTAssertTrue(scheduler.summaries.isEmpty)
    }

    func testAuthorizationIsRequestedOnlyWhenTheListenerEnablesTheSetting() async {
        let settings = makeTestSettings()
        let (controller, scheduler) = makeController(settings: settings, scheduler: Scheduler())
        let session = DownloadSession()
        controller.observe(session)
        session.queued(Song(videoId: "silent", title: "Silent", artist: "Artist"))
        await flushObservation()
        session.done("silent")
        await flushObservation()

        XCTAssertEqual(scheduler.authorizationRequests, 0)
        XCTAssertFalse(settings.notifyWhenDownloadBatchFinishes)

        await controller.enable()

        XCTAssertEqual(scheduler.authorizationRequests, 1)
        XCTAssertTrue(settings.notifyWhenDownloadBatchFinishes)
        await controller.enable()
        XCTAssertEqual(scheduler.authorizationRequests, 1, "an enabled setting must not ask again")
    }

    func testDeniedAuthorizationLeavesTheSettingOff() async {
        let settings = makeTestSettings()
        let scheduler = Scheduler()
        scheduler.authorizationGranted = false
        let (controller, _) = makeController(settings: settings, scheduler: scheduler)

        await controller.enable()

        XCTAssertFalse(settings.notifyWhenDownloadBatchFinishes)
        XCTAssertEqual(scheduler.authorizationRequests, 1)
    }
}
