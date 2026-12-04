import AppKit
import Observation
import OSLog
import QuotaKit

/// Owns the quota state shown in the menu bar and keeps it fresh.
@MainActor
@Observable
final class QuotaStore {
    /// Opening the panel refreshes only when data is older than this, since each CLI call takes ~2 s.
    private static let staleAfter: TimeInterval = 60
    /// Time for Wi-Fi to reconnect after a wake before the CLI may need the network to renew its token.
    private static let wakeGrace: TimeInterval = 30
    private static let logger = Logger(subsystem: "dev.elwen.antigravity-usage", category: "QuotaStore")

    private(set) var report: QuotaReport?
    private(set) var credits: Credits?
    private(set) var lastUpdated: Date?
    private(set) var errorMessage: String?
    private(set) var isRefreshing = false

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let notifier: QuotaNotifier
    @ObservationIgnored private let autoStarter: SessionAutoStarter
    /// Set when a refresh is requested while one runs (e.g. a new CLI path), so it is not dropped.
    @ObservationIgnored private var needsAnotherRefresh = false
    /// A CLI that cannot renew its token silently falls back to opening a sign-in page in the browser.
    /// That happens in a dark wake (Power Nap, lid closed: timers fire, the network is down) and right after
    /// a wake, so background polling pauses from sleep until shortly after a full wake.
    @ObservationIgnored private var backgroundPollingResumesAt = Date.distantPast
    /// Set when the CLI asked for a sign-in: polling again would open one more browser page per interval.
    /// Only an explicit refresh (Retry, a new CLI path) runs the CLI again until one succeeds.
    @ObservationIgnored private var isSignInRequired = false

    init(settings: AppSettings) {
        self.settings = settings
        let notifier = QuotaNotifier()
        self.notifier = notifier
        autoStarter = SessionAutoStarter(settings: settings, notifier: notifier)
        observeSleep()
    }

    private func observeSleep() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.backgroundPollingResumesAt = .distantFuture }
        }
        // Not posted for a dark wake, so polling stays paused until the user is back.
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.backgroundPollingResumesAt = Date().addingTimeInterval(Self.wakeGrace)
                // The poll loop resumed on wake, saw the pause and went back to sleep for a whole interval.
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Self.wakeGrace))
                    guard let self, Date() >= self.backgroundPollingResumesAt else { return }
                    await self.refreshIfStale()
                }
            }
        }
    }

    /// The bucket shown in the menu bar, for the group and window chosen in Settings.
    var headlineBucket: QuotaBucket? {
        report?.headlineBucket(groupName: settings.menuBarGroup, window: settings.menuBarWindow.quotaWindow)
    }

    /// Refreshes on the configured interval until the calling task is cancelled. The caller restarts
    /// this task when the interval changes; refreshIfStale avoids a redundant CLI run on each restart.
    func poll() async {
        while !Task.isCancelled {
            if Date() >= backgroundPollingResumesAt {
                await refreshIfStale()
            }
            try? await Task.sleep(for: .seconds(settings.refreshInterval))
        }
    }

    func refreshIfStale() async {
        if isSignInRequired { return }
        if let lastUpdated, Date().timeIntervalSince(lastUpdated) < Self.staleAfter { return }
        await refresh()
    }

    func refresh() async {
        guard !isRefreshing else {
            needsAnotherRefresh = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        repeat {
            needsAnotherRefresh = false
            await performRefresh()
        } while needsAnotherRefresh
    }

    private func performRefresh() async {
        // Screenshots and demos must never show the user's real usage: sample data, no CLI run.
        if DemoData.isEnabled {
            report = DemoData.report(now: Date())
            credits = DemoData.credits
            lastUpdated = Date()
            errorMessage = nil
            return
        }
        do {
            let runner = try makeRunner()
            let quotaData = try await runner.run(slashCommand: "/quota")
            let newReport = try QuotaDecoder.decodeReport(from: quotaData)
            notifyChanges(from: report, to: newReport)
            autoStarter.logSessionChanges(from: report, to: newReport)
            report = newReport
            lastUpdated = Date()
            errorMessage = nil
            isSignInRequired = false
            await refreshCredits(using: runner)
            guard !isSignInRequired else { return }
            // Last, because a prompt can take over a minute and the quota and credits should show first.
            report = await autoStarter.startSessionsIfNeeded(in: newReport, using: runner)
        } catch {
            isSignInRequired = error as? CLIRunError == .authenticationRequired
            errorMessage = Self.describe(error)
        }
    }

    private func notifyChanges(from previous: QuotaReport?, to current: QuotaReport) {
        guard settings.notificationsEnabled else { return }
        let alerts = QuotaAlertEvaluator.alerts(previous: previous, current: current, policy: settings.alertPolicy)
        notifier.post(alerts)
    }

    /// Asks for notification permission; returns whether it was granted.
    func requestNotificationPermission() async -> Bool {
        await notifier.requestAuthorization()
    }

    /// Whether the user has blocked notifications in System Settings.
    func areNotificationsDenied() async -> Bool {
        await notifier.isDenied()
    }

    /// Credits are secondary: a failure clears them rather than hiding valid quota data or showing stale credits.
    private func refreshCredits(using runner: CLIRunner) async {
        do {
            let creditsData = try await runner.run(slashCommand: "/credits")
            credits = try QuotaDecoder.decodeCredits(from: creditsData)
        } catch {
            credits = nil
            if error as? CLIRunError == .authenticationRequired {
                isSignInRequired = true
                errorMessage = Self.describe(error)
            }
            Self.logger.error("Credits refresh failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func makeRunner() throws -> CLIRunner {
        let locator = CLILocator(
            overridePath: settings.effectiveCLIOverride,
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser
        )
        return CLIRunner(executable: try locator.locate(), logFile: try Self.makeLogFileURL())
    }

    private static func makeLogFileURL() throws -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = caches.appending(path: Bundle.main.bundleIdentifier ?? "AntigravityUsage")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "cli.log")
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case let notFound as CLINotFoundError:
            return String(localized: "Antigravity CLI not found. Searched:", comment: "Followed by one folder path per line")
                + "\n" + notFound.searchedPaths.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n")
        case CLIRunError.authenticationRequired:
            return String(localized: "Not signed in. Run \"antigravity\" in a terminal once to sign in.")
        case CLIRunError.timedOut:
            return String(localized: "The Antigravity CLI did not answer in time.")
        case CLIRunError.launchFailed(let reason):
            return String(localized: "Could not start the Antigravity CLI: \(reason)", comment: "A system error message")
        case CLIRunError.terminatedBySignal(let signal):
            return String(localized: "The Antigravity CLI stopped unexpectedly (signal \(signal)).", comment: "A Unix signal number")
        case CLIRunError.exitFailure(let code, let message):
            return String(localized: "The Antigravity CLI failed (exit \(code)). \(message)", comment: "An exit code, then the CLI's own message")
        case QuotaDecodingError.commandFailed(_, let message), QuotaDecodingError.missingData(let message):
            return message.isEmpty ? String(localized: "No quota summary is available for this account.") : message
        case QuotaDecodingError.malformed:
            return String(localized: "Unexpected output from the Antigravity CLI. It may have changed format.")
        default:
            return error.localizedDescription
        }
    }
}
