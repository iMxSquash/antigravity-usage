import Foundation
import Observation
import OSLog
import QuotaKit

/// Owns the quota state shown in the menu bar and keeps it fresh.
@MainActor
@Observable
final class QuotaStore {
    /// Opening the panel refreshes only when data is older than this, since each CLI call takes ~2 s.
    private static let staleAfter: TimeInterval = 60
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

    init(settings: AppSettings) {
        self.settings = settings
        let notifier = QuotaNotifier()
        self.notifier = notifier
        autoStarter = SessionAutoStarter(settings: settings, notifier: notifier)
    }

    /// The bucket shown in the menu bar: the chosen group's most constrained bucket, or the most
    /// constrained one across all groups when no group is chosen or the chosen one disappeared.
    var headlineBucket: QuotaBucket? {
        guard let report else { return nil }
        if let name = settings.menuBarGroup, let group = report.groups.first(where: { $0.name == name }) {
            return group.limitingBucket
        }
        return report.limitingBucket
    }

    /// Refreshes on the configured interval until the calling task is cancelled. The caller restarts
    /// this task when the interval changes; refreshIfStale avoids a redundant CLI run on each restart.
    func poll() async {
        while !Task.isCancelled {
            await refreshIfStale()
            try? await Task.sleep(for: .seconds(settings.refreshInterval))
        }
    }

    func refreshIfStale() async {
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
            await refreshCredits(using: runner)
            // Last, because a prompt can take over a minute and the quota and credits should show first.
            report = await autoStarter.startSessionsIfNeeded(in: newReport, using: runner)
        } catch {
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
