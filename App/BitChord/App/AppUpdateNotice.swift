import BitChordCore
import Foundation
import Observation
import UIKit

enum AppUpdateCheckResult: Equatable {
    case updateAvailable, upToDate, failed, alreadyChecking
}

/// This launch's news of a newer release. It comes up by itself once, and Home's arrow reopens it
/// for as long as the app runs. Nothing is remembered between launches: closing the sheet, however
/// it is closed, only means "not now".
@MainActor @Observable
final class AppUpdateNotice {
    static let shared = AppUpdateNotice()

    private(set) var available: AppUpdate?
    private(set) var isManuallyChecking = false
    private var wasShown = false
    private var started = false
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    @ObservationIgnored private var checkGeneration = 0

    var isWaitingToShow: Bool { available != nil && !wasShown }

    /// The delay lets the shell render and queue restoration start before optional network work.
    func checkOnce(enabled: Bool = true, after delay: Duration = .seconds(3),
                   session: URLSession = BitChordHTTP.session, launch: AppLaunchOptions = .current) {
        guard enabled else { stopChecking(); return }
        // A UI test launch checks nothing, so a release can't cover what the test drives.
        guard !started, !launch.isUITest else { return }
        started = true
        checkGeneration += 1
        let generation = checkGeneration
        // The process owns this task so replacing the shell cannot cancel the launch's check.
        checkTask = Task(priority: .background) { await check(after: delay, session: session, generation: generation) }
    }

    /// A Settings-triggered check is independent of the automatic preference and presents an update
    /// immediately through the same release sheet used by the launch check.
    func checkManually(in router: AppRouter, after delay: Duration = .zero,
                       session: URLSession = BitChordHTTP.session,
                       currentVersion: String? = nil, currentBuild: String? = nil) async -> AppUpdateCheckResult {
        guard !isManuallyChecking else { return .alreadyChecking }
        isManuallyChecking = true
        defer { isManuallyChecking = false }
        do {
            try await Task.sleep(for: delay)
            let version = currentVersion ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let build = currentBuild ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            if let update = try await AppUpdate.fetch(currentVersion: version, currentBuild: build, session: session) {
                available = update
                present(in: router)
                return .updateAvailable
            }
            available = nil
            wasShown = false
            return .upToDate
        } catch is CancellationError {
            return .failed
        } catch {
            DiagnosticLog.shared.record(.warning, category: "AppUpdate", track: nil,
                                        message: "Manual update check failed (\(type(of: error)))")
            return .failed
        }
    }

    private func stopChecking() {
        let wasChecking = checkTask != nil
        checkGeneration += 1
        checkTask?.cancel()
        checkTask = nil
        available = nil
        wasShown = false
        if wasChecking { started = false }
    }

    private func check(after delay: Duration, session: URLSession, generation: Int) async {
        do {
            try await Task.sleep(for: delay)
            guard !Task.isCancelled, generation == checkGeneration else { return }
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            let update = try await AppUpdate.fetch(currentVersion: version, currentBuild: build, session: session)
            guard !Task.isCancelled, generation == checkGeneration else { return }
            available = update
        } catch is CancellationError {
            // Turning the preference off cancels the delayed check; this is not a failed request.
        } catch {
            DiagnosticLog.shared.record(.warning, category: "AppUpdate", track: nil,
                                        message: "Update check failed (\(type(of: error)))")
        }
        if generation == checkGeneration { checkTask = nil }
    }

    /// Opens the sheet by itself, once nothing else is on screen: a screen's own sheet or alert is
    /// known only to UIKit.
    func showOnce(in router: AppRouter, over screen: @MainActor () -> UIViewController? = CrashReports.screen,
                  checkingEvery interval: Duration = .seconds(1)) async {
        while isWaitingToShow, !Task.isCancelled {
            if router.sheet == nil, let screen = screen(), screen.presentedViewController == nil {
                return present(in: router)
            }
            try? await Task.sleep(for: interval)
        }
    }

    func present(in router: AppRouter) {
        guard let available else { return }
        wasShown = true
        router.present(.update(available))
    }

    /// Android's Download without an APK to fetch: the page opens outside the app and the sheet closes.
    static func download(in router: AppRouter) {
        router.openExternalURL(AppUpdate.downloadURL)
        router.dismissSheet()
    }
}
