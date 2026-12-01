import Foundation
import OSLog
import QuotaKit
import UserNotifications

/// Posts quota alerts as user notifications.
@MainActor
final class QuotaNotifier {
    nonisolated private static let logger = Logger(subsystem: "dev.elwen.antigravity-usage", category: "QuotaNotifier")

    /// The center keeps its delegate weakly, so the notifier owns it.
    private let presenter = ForegroundPresenter()

    /// UNUserNotificationCenter crashes in a process without a bundle identifier (e.g. `swift run`).
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    init() {
        center?.delegate = presenter
    }

    /// Returns whether the user allowed notifications.
    func requestAuthorization() async -> Bool {
        guard let center else { return false }
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            Self.logger.error("Notification authorization failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    func isDenied() async -> Bool {
        guard let center else { return false }
        return await center.notificationSettings().authorizationStatus == .denied
    }

    func post(_ alerts: [QuotaAlert]) {
        guard let center else { return }
        for alert in alerts {
            let content = UNMutableNotificationContent()
            content.title = Self.title(for: alert)
            content.body = Self.body(for: alert)
            content.sound = .default
            // One identifier per limit, so a newer alert replaces the older one instead of piling up.
            let request = UNNotificationRequest(identifier: Self.identifier(for: alert), content: content, trigger: nil)
            center.add(request) { error in
                if let error {
                    Self.logger.error("Posting notification failed: \(String(describing: error), privacy: .public)")
                }
            }
        }
    }

    /// A one-off message that is not a quota alert, such as an automatic session start.
    func post(title: String, body: String) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: title, content: content, trigger: nil)
        center.add(request) { error in
            if let error {
                Self.logger.error("Posting notification failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private static func identifier(for alert: QuotaAlert) -> String {
        switch alert {
        case .thresholdCrossed(let groupName, let bucket, _), .reset(let groupName, let bucket):
            "\(groupName)/\(bucket.id)"
        }
    }

    private static func title(for alert: QuotaAlert) -> String {
        switch alert {
        case .thresholdCrossed(let groupName, _, let threshold):
            threshold == 0
                ? String(localized: "\(groupName): limit reached", comment: "Notification title; a quota group")
                : String(localized: "\(groupName): \(threshold)% left", comment: "Notification title; a quota group")
        case .reset(let groupName, _):
            String(localized: "\(groupName): limit reset", comment: "Notification title; a quota group")
        }
    }

    private static func body(for alert: QuotaAlert) -> String {
        switch alert {
        case .thresholdCrossed(_, let bucket, _):
            let remaining = remainingSentence(for: bucket)
            guard let resetTime = bucket.resetTime else { return remaining }
            let day = resetTime.formatted(.dateTime.weekday(.wide).locale(AppLocale.current))
            let time = resetTime.formatted(.dateTime.hour().minute().locale(AppLocale.current))
            return remaining + " " + String(localized: "Resets \(day) \(time).", comment: "Notification body; a weekday, then a time")
        case .reset(_, let bucket):
            return availableAgainSentence(for: bucket)
        }
    }

    /// One whole sentence per window, so translations can phrase the limit's name in their own word order.
    private static func remainingSentence(for bucket: QuotaBucket) -> String {
        let percent = bucket.remainingPercent ?? 0
        return switch bucket.window {
        case .weekly: String(localized: "Weekly limit: \(percent)% remaining.", comment: "Notification body")
        case .fiveHour: String(localized: "5-hour limit: \(percent)% remaining.", comment: "Notification body")
        case .other: String(localized: "\(bucket.name) limit: \(percent)% remaining.", comment: "Notification body; quota window named by the CLI")
        }
    }

    private static func availableAgainSentence(for bucket: QuotaBucket) -> String {
        switch bucket.window {
        case .weekly: String(localized: "Your weekly limit is available again.", comment: "Notification body")
        case .fiveHour: String(localized: "Your 5-hour limit is available again.", comment: "Notification body")
        case .other: String(localized: "Your \(bucket.name.lowercased()) limit is available again.", comment: "Notification body; quota window named by the CLI")
        }
    }
}

/// Without a delegate, macOS drops banners while the app is frontmost, which is exactly
/// when the panel or Settings is open and a refresh runs.
private final class ForegroundPresenter: NSObject, UNUserNotificationCenterDelegate, Sendable {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
