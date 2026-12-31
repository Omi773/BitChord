import ActivityKit
import BitChordCore
import Downloads
import Foundation

/// Maps the live queue onto the compact state the Lock Screen and Dynamic Island can display.
enum DownloadProgressActivityContent {
    static func make(for state: DownloadSession.State, videoIDs: [String]) -> DownloadProgressAttributes.ContentState? {
        let wanted = Set(videoIDs)
        let items = state.items.filter { wanted.contains($0.videoId) }.sorted { $0.sequence < $1.sequence }
        guard !items.isEmpty else { return nil }

        var progress = 0.0
        var finished = 0
        var failed = 0
        for item in items {
            switch item.progress {
            case .queued:
                break
            case .running(let fraction):
                progress += min(max(fraction, 0), 1)
            case .done:
                progress += 1
                finished += 1
            case .failed:
                progress += 1
                finished += 1
                failed += 1
            }
        }

        let fraction = min(max(progress / Double(items.count), 0), 1)
        let percent = fraction == 1 ? 100 : Int(fraction * 100) / 5 * 5
        let current = items.first {
            if case .running = $0.progress { return true }
            return false
        } ?? items.first { $0.progress == .queued } ?? items[0]

        return DownloadProgressAttributes.ContentState(
            finishedCount: finished,
            failedCount: failed,
            totalCount: items.count,
            progressPercent: percent,
            currentTrackTitle: current.song.title,
            currentTrackArtist: current.song.artist
        )
    }
}

/// Keeps one Live Activity aligned with the current Downloads batch. The queue continues to own all
/// transfers; this only observes its existing state, including updates delivered after a background
/// URLSession wake.
@MainActor
final class DownloadProgressActivityController {
    private var tracker: ChangeTracker?
    private var activity: Activity<DownloadProgressAttributes>?
    private var batchVideoIDs: [String] = []
    private var batchVideoIDSet: Set<String> = []
    private var lastSequence: Int64 = 0
    private var attemptedStart = false
    private var pendingState: DownloadSession.State?
    private var reconcileTask: Task<Void, Never>?
    private var lastContent: DownloadProgressAttributes.ContentState?

    func observe(_ session: DownloadSession) {
        activity = Activity<DownloadProgressAttributes>.activities.first {
            $0.activityState == .active || $0.activityState == .stale
        }
        tracker = ChangeTracker.track({ session.state }) { [weak self] state in
            self?.enqueue(state)
        }
    }

    private func enqueue(_ state: DownloadSession.State) {
        pendingState = state
        guard reconcileTask == nil else { return }
        reconcileTask = Task { [weak self] in
            guard let self else { return }
            while let state = self.pendingState {
                self.pendingState = nil
                await self.apply(state)
            }
            self.reconcileTask = nil
        }
    }

    private func apply(_ state: DownloadSession.State) async {
        guard state.busy else {
            await endBatch()
            return
        }

        if batchVideoIDs.isEmpty {
            beginBatch(from: state)
        } else {
            extendBatch(with: state)
        }
        guard let content = DownloadProgressActivityContent.make(for: state, videoIDs: batchVideoIDs) else { return }

        if activity == nil {
            guard !attemptedStart else { return }
            attemptedStart = true
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            do {
                let initial = ActivityContent(state: content, staleDate: Date().addingTimeInterval(300), relevanceScore: 75)
                activity = try Activity.request(attributes: DownloadProgressAttributes(), content: initial, pushType: nil)
                lastContent = content
            } catch {
                DebugLog.w("Downloads", "could not start download progress activity", error: error)
            }
        } else if lastContent != content, let activity {
            lastContent = content
            let update = ActivityContent(state: content, staleDate: Date().addingTimeInterval(300), relevanceScore: 75)
            await activity.update(update)
        }
    }

    private func beginBatch(from state: DownloadSession.State) {
        let items = state.items.sorted { $0.sequence < $1.sequence }
        batchVideoIDs = items
            .filter { $0.sequence > state.settledAt || !$0.progress.settled }
            .map(\.videoId)
        batchVideoIDSet = Set(batchVideoIDs)
        lastSequence = items.map(\.sequence).max() ?? 0
    }

    private func extendBatch(with state: DownloadSession.State) {
        let items = state.items.sorted { $0.sequence < $1.sequence }
        let present = Set(items.map(\.videoId))
        batchVideoIDs.removeAll { !present.contains($0) }
        batchVideoIDSet = Set(batchVideoIDs)

        for item in items where !batchVideoIDSet.contains(item.videoId)
            && (item.sequence > lastSequence || !item.progress.settled) {
            batchVideoIDs.append(item.videoId)
            batchVideoIDSet.insert(item.videoId)
        }
        lastSequence = max(lastSequence, items.map(\.sequence).max() ?? 0)
    }

    private func endBatch() async {
        if let activity {
            self.activity = nil
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        batchVideoIDs = []
        batchVideoIDSet = []
        lastSequence = 0
        attemptedStart = false
        lastContent = nil
    }
}
