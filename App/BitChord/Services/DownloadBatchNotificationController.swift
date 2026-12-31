import BitChordCore
import Downloads
import Foundation
import UIKit
import UserNotifications

@MainActor
protocol DownloadBatchNotificationScheduling {
    func requestAuthorization() async -> Bool
    func scheduleSummary(completed: Int, failed: Int) async
}

@MainActor
final class LocalDownloadBatchNotificationScheduler: DownloadBatchNotificationScheduling {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func requestAuthorization() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            DebugLog.w("Downloads", "could not request download notification authorization", error: error)
            return false
        }
    }

    func scheduleSummary(completed: Int, failed: Int) async {
        let content = UNMutableNotificationContent()
        content.title = L10n.downloadsFinished
        content.body = [
            completed > 0 ? L10n.downloadDoneCount(completed) : nil,
            failed > 0 ? L10n.downloadFailedCount(failed) : nil,
        ].compactMap { $0 }.joined(separator: " · ")
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "download-batch-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        await withCheckedContinuation { continuation in
            center.add(request) { error in
                if let error {
                    DebugLog.w("Downloads", "could not schedule download batch notification", error: error)
                }
                continuation.resume()
            }
        }
    }
}

/// Watches batch boundaries in the in-memory download session. The session clock and item sequence
/// distinguish this batch from older settled rows, including when the user cancels its final jobs.
@MainActor
final class DownloadBatchNotificationController {
    private let settings: AppSettings
    private let scheduler: any DownloadBatchNotificationScheduling
    private var tracker: ChangeTracker?
    private var lastSettledAt: Int64 = 0
    private var observedBusyIDs: Set<String> = []
    private var isBackgrounded: Bool
    private var requestingAuthorization = false

    init(
        settings: AppSettings,
        scheduler: (any DownloadBatchNotificationScheduling)? = nil,
        isBackgrounded: Bool = UIApplication.shared.applicationState == .background
    ) {
        self.settings = settings
        self.scheduler = scheduler ?? LocalDownloadBatchNotificationScheduler()
        self.isBackgrounded = isBackgrounded
    }

    func observe(_ session: DownloadSession) {
        let initial = session.state
        lastSettledAt = initial.settledAt
        observedBusyIDs = Set(initial.items.filter { !$0.progress.settled }.map(\.videoId))
        tracker = ChangeTracker.track({ session.state }, initial: false) { [weak self] state in
            self?.sessionChanged(state)
        }
    }

    func setBackgrounded(_ backgrounded: Bool) {
        isBackgrounded = backgrounded
    }

    /// Called only from the setting's explicit enable action. Authorization is never requested at
    /// launch or merely because the session is being observed.
    func enable() async {
        guard !settings.notifyWhenDownloadBatchFinishes, !requestingAuthorization else { return }
        requestingAuthorization = true
        defer { requestingAuthorization = false }
        if await scheduler.requestAuthorization() {
            settings.notifyWhenDownloadBatchFinishes = true
        }
    }

    private func sessionChanged(_ state: DownloadSession.State) {
        let boundary = state.settledAt
        guard boundary > lastSettledAt else {
            if boundary < lastSettledAt {
                lastSettledAt = boundary
                observedBusyIDs.removeAll()
            }
            observedBusyIDs.formUnion(state.items.filter { !$0.progress.settled }.map(\.videoId))
            return
        }

        let sequenceItems = state.items.filter { $0.sequence > lastSettledAt && $0.sequence <= boundary }
        let retriedItems = state.items.filter { observedBusyIDs.contains($0.videoId) && $0.progress.settled }
        var batchItems = Dictionary(uniqueKeysWithValues: sequenceItems.map { ($0.videoId, $0) })
        for item in retriedItems { batchItems[item.videoId] = item }

        let completed = batchItems.values.count { $0.progress == .done }
        let failed = batchItems.values.count {
            if case .failed = $0.progress { return true }
            return false
        }
        lastSettledAt = boundary
        observedBusyIDs = Set(state.items.filter { !$0.progress.settled }.map(\.videoId))

        guard isBackgrounded, settings.notifyWhenDownloadBatchFinishes,
              completed + failed > 0 else { return }
        Task { await scheduler.scheduleSummary(completed: completed, failed: failed) }
    }
}
