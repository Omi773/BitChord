import Foundation
import MediaPlayer

/// Which system commands currently have an action in the playback session.
public struct RemoteCommandAvailability: Equatable, Sendable {
    public let hasItem: Bool
    public let canGoNext: Bool
    public let canGoPrevious: Bool
    public let canSeek: Bool

    public init(hasItem: Bool = false, canGoNext: Bool = false, canGoPrevious: Bool = false, canSeek: Bool = false) {
        self.hasItem = hasItem
        self.canGoNext = canGoNext
        self.canGoPrevious = canGoPrevious
        self.canSeek = canSeek
    }

    public static let unavailable = RemoteCommandAvailability()
}

/// Registers the engine's remote-command handler with the system. The default wraps
/// `MPRemoteCommandCenter`; tests inject a fake and call the handler directly (an
/// `MPRemoteCommandEvent` can't be constructed outside the system).
@MainActor
public protocol RemoteCommandRegistering: AnyObject {
    func activate(handler: @escaping @MainActor (RemoteCommand) -> RemoteCommandResult)
    func deactivate()
    /// Enables only commands that have an action in the current queue and playhead state.
    func updateAvailability(_ availability: RemoteCommandAvailability)
    /// Lights the like/dislike buttons for the current item.
    func updateFeedback(isLiked: Bool, isDisliked: Bool)
}

public extension RemoteCommandRegistering {
    func updateAvailability(_ availability: RemoteCommandAvailability) {}
}

/// `MPRemoteCommandCenter.shared()`.
@MainActor
public final class SystemRemoteCommandCenter: RemoteCommandRegistering {
    private let center: MPRemoteCommandCenter
    private var targets: [(MPRemoteCommand, Any)] = []
    private var isActive = false
    private var availability = RemoteCommandAvailability.unavailable
    /// Whether the lock screen shows ±15 s skip buttons. Off: on iOS they *replace* next/previous,
    /// which is right for a podcast app and wrong for this one.
    public var showsSkipIntervals: Bool
    /// Whether like/dislike are offered (the Android notification's heart). On iPhone the system
    /// may present feedback commands in a menu that takes the previous-track slot on the lock
    /// screen; turn this off to keep previous there. CarPlay and the watch show them alongside.
    public var showsFeedbackCommands: Bool

    public init(center: MPRemoteCommandCenter = .shared(), showsSkipIntervals: Bool = false, showsFeedbackCommands: Bool = true) {
        self.center = center
        self.showsSkipIntervals = showsSkipIntervals
        self.showsFeedbackCommands = showsFeedbackCommands
    }

    public func activate(handler: @escaping @MainActor (RemoteCommand) -> RemoteCommandResult) {
        deactivate()
        isActive = true
        func add(_ command: MPRemoteCommand, _ map: @escaping (MPRemoteCommandEvent) -> RemoteCommand?) {
            command.isEnabled = false
            let target = command.addTarget { event in
                guard let mapped = map(event) else { return .commandFailed }
                return Self.onMain { handler(mapped) }.status
            }
            targets.append((command, target))
        }
        add(center.playCommand) { _ in .play }
        add(center.pauseCommand) { _ in .pause }
        add(center.togglePlayPauseCommand) { _ in .togglePlayPause }
        add(center.stopCommand) { _ in .stop }
        add(center.nextTrackCommand) { _ in .nextTrack }
        add(center.previousTrackCommand) { _ in .previousTrack }
        add(center.changePlaybackPositionCommand) { event in
            (event as? MPChangePlaybackPositionCommandEvent).map { .changePlaybackPosition($0.positionTime) }
        }
        center.changePlaybackRateCommand.supportedPlaybackRates = [0.5, 0.75, 1, 1.25, 1.5, 2]
        add(center.changePlaybackRateCommand) { event in
            (event as? MPChangePlaybackRateCommandEvent).map { .changePlaybackRate($0.playbackRate) }
        }
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]
        add(center.skipForwardCommand) { event in .skipForward((event as? MPSkipIntervalCommandEvent)?.interval ?? 15) }
        add(center.skipBackwardCommand) { event in .skipBackward((event as? MPSkipIntervalCommandEvent)?.interval ?? 15) }
        center.likeCommand.localizedTitle = "Like"
        center.likeCommand.localizedShortTitle = "Like"
        center.dislikeCommand.localizedTitle = "Dislike"
        center.dislikeCommand.localizedShortTitle = "Dislike"
        add(center.likeCommand) { [center] _ in .like(wasActive: center.likeCommand.isActive) }
        add(center.dislikeCommand) { [center] _ in .dislike(wasActive: center.dislikeCommand.isActive) }
        applyAvailability()
    }

    public func deactivate() {
        isActive = false
        for (command, target) in targets {
            command.removeTarget(target)
            command.isEnabled = false
        }
        targets.removeAll()
        availability = .unavailable
    }

    public func updateAvailability(_ availability: RemoteCommandAvailability) {
        guard availability != self.availability else { return }
        self.availability = availability
        if isActive { applyAvailability() }
    }

    private func applyAvailability() {
        guard isActive else { return }
        let hasItem = availability.hasItem
        center.playCommand.isEnabled = hasItem
        center.pauseCommand.isEnabled = hasItem
        center.togglePlayPauseCommand.isEnabled = hasItem
        center.stopCommand.isEnabled = hasItem
        center.nextTrackCommand.isEnabled = hasItem && availability.canGoNext
        center.previousTrackCommand.isEnabled = hasItem && availability.canGoPrevious
        center.changePlaybackPositionCommand.isEnabled = hasItem && availability.canSeek
        center.changePlaybackRateCommand.isEnabled = hasItem
        center.skipForwardCommand.isEnabled = showsSkipIntervals && hasItem && availability.canSeek
        center.skipBackwardCommand.isEnabled = showsSkipIntervals && hasItem && availability.canSeek
        center.likeCommand.isEnabled = showsFeedbackCommands && hasItem
        center.dislikeCommand.isEnabled = showsFeedbackCommands && hasItem
    }

    public func updateFeedback(isLiked: Bool, isDisliked: Bool) {
        center.likeCommand.isActive = isLiked
        center.dislikeCommand.isActive = isDisliked
    }

    /// The command center calls its targets on the main thread; hop there if it ever doesn't.
    nonisolated private static func onMain(_ body: @MainActor () -> RemoteCommandResult) -> RemoteCommandResult {
        if Thread.isMainThread {
            return MainActor.assumeIsolated { body() }
        }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { body() } }
    }
}

extension RemoteCommandResult {
    var status: MPRemoteCommandHandlerStatus {
        switch self {
        case .success: return .success
        case .noSuchContent: return .noSuchContent
        case .noActionableNowPlayingItem: return .noActionableNowPlayingItem
        case .commandFailed: return .commandFailed
        }
    }
}
