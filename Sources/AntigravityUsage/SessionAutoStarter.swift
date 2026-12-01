import Foundation
import OSLog
import QuotaKit

/// Starts a group's 5-hour session window with a tiny prompt when the window is idle, like Claude Usage
/// Tracker's auto-start. It checks its own premise: if a prompt does not start the window, or attempts keep
/// failing, it turns itself off for that group instead of spending quota every few hours.
@MainActor
final class SessionAutoStarter {
    /// At most one attempt per group per window length, even across app restarts.
    private static let cooldown: TimeInterval = 5 * 60 * 60
    private static let cooldownHours = Int(cooldown / 3_600)
    /// A model turn takes far longer than a quota read.
    private static let promptTimeout: TimeInterval = 90
    /// A failed attempt may still have reached a model and spent quota, so retries are limited.
    private static let maxConsecutiveFailures = 2
    private static let prompt = "Reply with the single word OK. Do not use any tools."
    private static let workspaceFolder = "auto-start-workspace"
    private static let logger = Logger(subsystem: "dev.elwen.antigravity-usage", category: "SessionAutoStart")

    private let settings: AppSettings
    private let notifier: QuotaNotifier
    private var consecutiveFailures: [String: Int] = [:]
    /// Groups prompted whose window did not show a reset time yet; confirmed or turned off on the next refresh,
    /// because the server may publish the reset time with a delay.
    private var awaitingConfirmation: [String: ModelInfo] = [:]

    init(settings: AppSettings, notifier: QuotaNotifier) {
        self.settings = settings
        self.notifier = notifier
    }

    /// Returns the freshest report after any start, so the panel shows the new window right away.
    func startSessionsIfNeeded(in report: QuotaReport, using runner: CLIRunner) async -> QuotaReport {
        confirmPendingStarts(in: report)
        var latest = report
        for group in report.groups where isEligible(group) {
            latest = await start(groupName: group.name, latest: latest, runner: runner)
        }
        return latest
    }

    /// Evidence for how Antigravity's window really behaves, readable with `log show`.
    func logSessionChanges(from previous: QuotaReport?, to current: QuotaReport) {
        for group in current.groups {
            guard let session = group.bucket(for: .fiveHour) else { continue }
            let before = previous?.groups.first { $0.name == group.name }?.bucket(for: .fiveHour)
            guard before != session else { continue }
            Self.logger.info("""
                5-hour window of \(group.name, privacy: .public): disabled=\(session.isDisabled, privacy: .public) \
                fraction=\(String(describing: session.remainingFraction), privacy: .public) \
                reset=\(String(describing: session.resetTime), privacy: .public)
                """)
        }
    }

    private func isEligible(_ group: QuotaGroup) -> Bool {
        guard isEnabled(group.name), awaitingConfirmation[group.name] == nil,
              SessionAutoStart.shouldStart(group)
        else { return false }
        guard let lastAttempt = settings.autoStartLastAttempt[group.name] else { return true }
        return Date().timeIntervalSince(lastAttempt) >= Self.cooldown
    }

    private func isEnabled(_ groupName: String) -> Bool {
        settings.autoStartGroups.contains(groupName)
    }

    private func start(groupName: String, latest: QuotaReport, runner: CLIRunner) async -> QuotaReport {
        settings.autoStartLastAttempt[groupName] = Date()
        do {
            // Re-checked right before spending: the report can be minutes old, and a prompt sent with no
            // weekly quota left could draw on paid AI credits.
            let fresh = try QuotaDecoder.decodeReport(from: await runner.run(slashCommand: "/quota"))
            guard let group = fresh.groups.first(where: { $0.name == groupName }), SessionAutoStart.shouldStart(group) else {
                return fresh
            }
            let models = ModelCatalog.parse(String(decoding: try await runner.listModels(), as: UTF8.self))
            guard let model = ModelCatalog.cheapestModel(for: group, in: models) else {
                turnOff(groupName, reason: String(localized: "No low-cost model of this group was found, so auto-start was turned off."))
                return fresh
            }
            let workspace = try Self.makeEmptyWorkspace()
            // The user may have turned the switch off during the awaits above.
            guard isEnabled(groupName) else { return fresh }
            let output = try await runner.sendPrompt(Self.prompt, model: model.id, workingDirectory: workspace, timeout: Self.promptTimeout)
            if try QuotaDecoder.decodePromptTokens(from: output) == 0 {
                recordFailure(groupName, String(localized: "The last attempt reached no model."))
                return fresh
            }
            let after = try QuotaDecoder.decodeReport(from: await runner.run(slashCommand: "/quota"))
            logSessionChanges(from: fresh, to: after)
            consecutiveFailures[groupName] = nil
            awaitingConfirmation[groupName] = model
            confirmPendingStarts(in: after, finalCheck: false)
            return after
        } catch {
            Self.logger.error("Auto-start for \(groupName, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            recordFailure(groupName, String(localized: "The last attempt failed."))
            return latest
        }
    }

    /// A started window shows a reset time. Without one right after the prompt, the decision waits for the next
    /// refresh (`finalCheck`) before concluding that a message does not start Antigravity's window.
    private func confirmPendingStarts(in report: QuotaReport, finalCheck: Bool = true) {
        for (groupName, model) in awaitingConfirmation {
            guard let group = report.groups.first(where: { $0.name == groupName }) else { continue }
            if SessionAutoStart.windowStarted(group) {
                awaitingConfirmation[groupName] = nil
                announceStart(groupName, model: model)
            } else if finalCheck {
                awaitingConfirmation[groupName] = nil
                turnOff(groupName, reason: String(localized: "A message did not start the 5-hour window, so auto-start cannot help and was turned off."))
            } else {
                record(groupName, String(
                    localized: "Prompt sent with \(model.displayName). Waiting for the 5-hour window to show a reset time.",
                    comment: "A model name"
                ))
            }
        }
    }

    private func announceStart(_ groupName: String, model: ModelInfo) {
        let time = Date().formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLocale.current))
        record(groupName, String(localized: "Started a session on \(time) with \(model.displayName).", comment: "A date and time, then a model name"))
        if settings.notificationsEnabled {
            notifier.post(
                title: String(localized: "\(groupName): session started", comment: "Notification title; a quota group"),
                body: String(localized: "A new 5-hour session was started automatically.", comment: "Notification body")
            )
        }
    }

    private func recordFailure(_ groupName: String, _ message: String) {
        let failures = (consecutiveFailures[groupName] ?? 0) + 1
        consecutiveFailures[groupName] = failures
        guard failures < Self.maxConsecutiveFailures else {
            consecutiveFailures[groupName] = nil
            let outcome = String(localized: "After \(failures) failed attempts in a row, auto-start was turned off.")
            turnOff(groupName, reason: "\(message) \(outcome)")
            return
        }
        let retry = String(localized: "It will be retried in \(Self.cooldownHours) hours.")
        record(groupName, "\(message) \(retry)")
    }

    private func turnOff(_ groupName: String, reason: String) {
        settings.autoStartGroups.remove(groupName)
        record(groupName, reason)
    }

    private func record(_ groupName: String, _ status: String) {
        settings.autoStartStatus[groupName] = status
        Self.logger.info("Auto-start for \(groupName, privacy: .public): \(status, privacy: .public)")
    }

    /// A fresh empty folder owned by the app for every run, so the agent's workspace is never the user's
    /// files or "/", and nothing a previous run left behind becomes context for the next one.
    private static func makeEmptyWorkspace() throws -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = caches
            .appending(path: Bundle.main.bundleIdentifier ?? "AntigravityUsage")
            .appending(path: workspaceFolder)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
