import Foundation
import QuotaKit

/// Sample quota shown instead of the user's real data when the app is launched with `-DemoMode YES`
/// (for screenshots and demos). Nothing here comes from the CLI or the user's account.
enum DemoData {
    private static let launchArgumentKey = "DemoMode"
    private static let hour: TimeInterval = 3_600
    private static let day: TimeInterval = 24 * hour

    /// Read from the argument domain, so passing `-DemoMode YES` at launch is enough and nothing is persisted.
    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: launchArgumentKey)
    }

    static let credits = Credits(remaining: 250, upgradeURL: nil)

    static func report(now: Date) -> QuotaReport {
        QuotaReport(summary: "", groups: [
            QuotaGroup(
                name: "Gemini Models",
                detail: "Models within this group: Gemini 4 Neon, Gemini 4 Carbon, Gemini 4 Hydrogen, Gemini 3.8 Flash",
                buckets: [
                    bucket("gemini-weekly", .weekly, "weekly", remaining: 0.62, resetsIn: 3 * day + 4 * hour, now: now),
                    bucket("gemini-5h", .fiveHour, "5h", remaining: 0.38, resetsIn: 2 * hour + 40 * 60, now: now),
                ]
            ),
            QuotaGroup(
                name: "Claude and GPT models",
                detail: "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5, GPT-OSS 120B",
                buckets: [
                    bucket("3p-weekly", .weekly, "weekly", remaining: 0.71, resetsIn: 4 * day + 6 * hour, now: now),
                    bucket("3p-5h", .fiveHour, "5h", remaining: 0.15, resetsIn: hour + 5 * 60, now: now),
                ]
            ),
        ])
    }

    private static func bucket(
        _ id: String,
        _ window: QuotaWindow,
        _ name: String,
        remaining: Double,
        resetsIn interval: TimeInterval,
        now: Date
    ) -> QuotaBucket {
        QuotaBucket(
            id: id, name: name, detail: "", window: window,
            remainingFraction: remaining, resetTime: now.addingTimeInterval(interval), isDisabled: false
        )
    }
}
