import ActivityKit
import BackgroundTasks
import BitChordCore
import Downloads
import Foundation
import Observation

@MainActor
final class DownloadBackgroundCoordinator {
    static let taskIdentifier = "com.music.bitchord.download.*"
    private static let requestPrefix = "com.music.bitchord.download."

    private let manager: DownloadManager
    private var isObserving = false
    private var isHandlingTask = false
    private var didAttemptContinuedTask = false
    private var submittedIdentifier: String?
    @available(iOS 16.1, *) private var activity: Activity<DownloadActivityAttributes>?

    init(manager: DownloadManager) {
        self.manager = manager
    }

    func startObserving() {
        guard !isObserving else { return }
        isObserving = true
        if #available(iOS 16.1, *) {
            activity = Activity<DownloadActivityAttributes>.activities.first
        }
        observeSession()
        synchronize(manager.session.state)
    }

    private func observeSession() {
        withObservationTracking {
            _ = manager.session.state
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.synchronize(self.manager.session.state)
                self.observeSession()
            }
        }
    }

    private func synchronize(_ state: DownloadSession.State) {
        guard state.busy else {
            didAttemptContinuedTask = false
            cancelPendingTask()
            if #available(iOS 16.1, *) { endActivity() }
            return
        }
        if #available(iOS 26.0, *) { submitContinuedTask(for: state) }
        if #available(iOS 16.1, *) { updateActivity(for: state) }
    }

    @available(iOS 26.0, *)
    private func submitContinuedTask(for state: DownloadSession.State) {
        guard submittedIdentifier == nil, !isHandlingTask, !didAttemptContinuedTask,
              let item = Self.currentItem(in: state) else { return }
        didAttemptContinuedTask = true
        let identifier = Self.requestPrefix + UUID().uuidString
        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier,
            title: item.song.title,
            subtitle: Self.subtitle(for: item)
        )
        request.strategy = BGContinuedProcessingTaskRequest.SubmissionStrategy.queue
        do {
            try BGTaskScheduler.shared.submit(request)
            submittedIdentifier = identifier
        } catch {
            DebugLog.w("Downloads", "could not submit continued download task", error: error)
        }
    }

    @available(iOS 26.0, *)
    func handle(_ task: BGContinuedProcessingTask) {
        startObserving()
        submittedIdentifier = nil
        isHandlingTask = true
        let cancellation = DownloadTaskCancellation()
        task.expirationHandler = { cancellation.cancel() }
        let work = Task { @MainActor [self] in
            var success = false
            defer {
                isHandlingTask = false
                task.setTaskCompleted(success: success)
            }
            while !Task.isCancelled {
                let state = manager.session.state
                task.progress.totalUnitCount = Int64(max(state.items.count, 1)) * 10_000
                task.progress.completedUnitCount = Int64((state.fraction * Double(task.progress.totalUnitCount)).rounded(.down))
                if let item = Self.currentItem(in: state) {
                    task.updateTitle(item.song.title, subtitle: Self.subtitle(for: item))
                }
                guard state.busy else {
                    success = state.failed == 0
                    return
                }
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch {
                    return
                }
            }
        }
        cancellation.install(work)
    }

    private func cancelPendingTask() {
        guard let identifier = submittedIdentifier else { return }
        if #available(iOS 26.0, *) {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        }
        submittedIdentifier = nil
    }

    @available(iOS 16.1, *)
    private func updateActivity(for state: DownloadSession.State) {
        guard let item = Self.currentItem(in: state) else { return }
        let contentState = Self.activityState(for: item, in: state)
        let content = ActivityContent(state: contentState, staleDate: Date.now.addingTimeInterval(60), relevanceScore: 80)
        if let activity {
            Task { await activity.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            do {
                activity = try Activity.request(
                    attributes: DownloadActivityAttributes(),
                    content: content,
                    pushType: nil
                )
            } catch {
                DebugLog.w("Downloads", "could not start download Live Activity", error: error)
            }
        }
    }

    @available(iOS 16.1, *)
    private func endActivity() {
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private static func currentItem(in state: DownloadSession.State) -> DownloadSession.Item? {
        if let running = state.items.first(where: {
            if case .running = $0.progress { return true }
            return false
        }) { return running }
        return state.items.first(where: { !$0.progress.settled }) ?? state.items.last
    }

    private static func subtitle(for item: DownloadSession.Item) -> String {
        let artist = item.song.artist.isEmpty ? L10n.unknownArtist : item.song.artist
        let current = ByteCountFormatter.string(fromByteCount: item.bytesCompleted ?? 0, countStyle: .file)
        if let total = item.bytesTotal, total > 0 {
            return "\(artist) · \(current) / \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))"
        }
        return "\(artist) · \(current)"
    }

    @available(iOS 16.1, *)
    private static func activityState(for item: DownloadSession.Item, in state: DownloadSession.State) -> DownloadActivityAttributes.ContentState {
        let fraction: Double
        if case .running(let value) = item.progress { fraction = value }
        else if item.progress == .done { fraction = 1 }
        else { fraction = 0 }
        return DownloadActivityAttributes.ContentState(
            title: item.song.title,
            artist: item.song.artist.isEmpty ? L10n.unknownArtist : item.song.artist,
            fraction: min(max(fraction, 0), 1),
            downloadedBytes: item.bytesCompleted ?? 0,
            totalBytes: item.bytesTotal,
            completedTracks: state.finished,
            totalTracks: state.items.count
        )
    }
}

private final class DownloadTaskCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var wasCancelled = false

    func install(_ task: Task<Void, Never>) {
        let cancelNow = lock.withLock {
            guard !wasCancelled else { return true }
            self.task = task
            return false
        }
        if cancelNow { task.cancel() }
    }

    func cancel() {
        let task = lock.withLock {
            wasCancelled = true
            return self.task
        }
        task?.cancel()
    }
}
