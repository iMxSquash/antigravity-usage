import Foundation
import Testing
@testable import QuotaKit

private let now = Date(timeIntervalSince1970: 1_796_000_000)
private let hour: TimeInterval = 3_600

private func bucket(
    _ window: QuotaWindow,
    resetsIn interval: TimeInterval?,
    disabled: Bool = false
) -> QuotaBucket {
    QuotaBucket(
        id: "bucket", name: "", detail: "", window: window, remainingFraction: 0.5,
        resetTime: interval.map(now.addingTimeInterval), isDisabled: disabled
    )
}

@Suite("QuotaBucket.elapsedFraction")
struct QuotaWindowTests {
    @Test("measures the elapsed share of a 5-hour window from its reset time")
    func fiveHourWindow() throws {
        let fraction = try #require(bucket(.fiveHour, resetsIn: 4 * hour).elapsedFraction(at: now))

        #expect(abs(fraction - 0.2) < 1e-9)
    }

    @Test("measures the elapsed share of a weekly window from its reset time")
    func weeklyWindow() throws {
        let fraction = try #require(bucket(.weekly, resetsIn: 3.5 * 24 * hour).elapsedFraction(at: now))

        #expect(abs(fraction - 0.5) < 1e-9)
    }

    @Test("clamps to the window when the reset time is out of range")
    func clampsOutOfRange() {
        #expect(bucket(.fiveHour, resetsIn: -hour).elapsedFraction(at: now) == 1)
        #expect(bucket(.fiveHour, resetsIn: 6 * hour).elapsedFraction(at: now) == 0)
    }

    @Test("is unknown without a reset time, for a disabled bucket or an unknown window")
    func unknownCases() {
        #expect(bucket(.fiveHour, resetsIn: nil).elapsedFraction(at: now) == nil)
        #expect(bucket(.weekly, resetsIn: hour, disabled: true).elapsedFraction(at: now) == nil)
        #expect(bucket(.other("daily"), resetsIn: hour).elapsedFraction(at: now) == nil)
    }
}

private func report() -> QuotaReport {
    func bucket(_ id: String, _ window: QuotaWindow, _ fraction: Double, disabled: Bool = false) -> QuotaBucket {
        QuotaBucket(
            id: id, name: "", detail: "", window: window, remainingFraction: fraction,
            resetTime: now, isDisabled: disabled
        )
    }
    return QuotaReport(summary: "", groups: [
        QuotaGroup(name: "Gemini", detail: "", buckets: [
            bucket("gemini-5h", .fiveHour, 0.4),
            bucket("gemini-weekly", .weekly, 0.7),
        ]),
        QuotaGroup(name: "Claude", detail: "", buckets: [
            bucket("claude-5h", .fiveHour, 1, disabled: true),
            bucket("claude-weekly", .weekly, 0),
        ]),
    ])
}

@Suite("QuotaReport.headlineBucket")
struct HeadlineBucketTests {
    @Test("follows the most constrained bucket across all groups and windows by default")
    func mostConstrainedOverall() {
        #expect(report().headlineBucket(groupName: nil, window: nil)?.id == "claude-weekly")
    }

    @Test("follows the chosen window across all groups")
    func chosenWindow() {
        #expect(report().headlineBucket(groupName: nil, window: .fiveHour)?.id == "gemini-5h")
    }

    @Test("falls back to all groups when the chosen group is missing")
    func missingGroup() {
        #expect(report().headlineBucket(groupName: "Removed", window: .weekly)?.id == "claude-weekly")
    }

    @Test("follows each chosen window of the chosen group, and the lowest of both by default")
    func eachWindowOfChosenGroup() {
        #expect(report().headlineBucket(groupName: "Gemini", window: .fiveHour)?.id == "gemini-5h")
        #expect(report().headlineBucket(groupName: "Gemini", window: .weekly)?.id == "gemini-weekly")
        #expect(report().headlineBucket(groupName: "Gemini", window: nil)?.id == "gemini-5h")
    }

    @Test("never switches to another window when the chosen one is paused")
    func pausedWindow() {
        #expect(report().headlineBucket(groupName: "Claude", window: .fiveHour) == nil)
        #expect(report().headlineBucket(groupName: "Claude", window: .weekly)?.id == "claude-weekly")
    }

    @Test("skips a paused window when following the most constrained limit")
    func pausedWindowMostConstrained() {
        #expect(report().headlineBucket(groupName: "Claude", window: nil)?.id == "claude-weekly")
    }
}
