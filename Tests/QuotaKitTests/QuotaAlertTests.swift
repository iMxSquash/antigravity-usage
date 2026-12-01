import Foundation
import Testing
@testable import QuotaKit

private let weekStart = Date(timeIntervalSince1970: 1_796_000_000)
private let nextWeek = weekStart.addingTimeInterval(7 * 86_400)
private let defaultPolicy = QuotaAlertPolicy(thresholds: [25, 10, 0], notifyOnReset: true)

private func report(
    fraction: Double?,
    resetTime: Date? = weekStart,
    disabled: Bool = false,
    groupName: String = "Gemini Models"
) -> QuotaReport {
    let bucket = QuotaBucket(
        id: "gemini-weekly", name: "Weekly Limit Remaining", detail: "", window: .weekly,
        remainingFraction: fraction, resetTime: resetTime, isDisabled: disabled
    )
    return QuotaReport(summary: "", groups: [QuotaGroup(name: groupName, detail: "", buckets: [bucket])])
}

@Suite("QuotaAlertEvaluator")
struct QuotaAlertTests {
    @Test("never alerts on the first report")
    func silentOnLaunch() {
        let alerts = QuotaAlertEvaluator.alerts(previous: nil, current: report(fraction: 0), policy: defaultPolicy)

        #expect(alerts.isEmpty)
    }

    @Test("alerts once when a threshold is crossed downward")
    func crossesThreshold() {
        let alerts = QuotaAlertEvaluator.alerts(
            previous: report(fraction: 0.30), current: report(fraction: 0.24), policy: defaultPolicy
        )

        #expect(alerts.count == 1)
        guard case .thresholdCrossed(let groupName, _, let threshold) = alerts.first else {
            Issue.record("Expected a threshold alert, got \(alerts)")
            return
        }
        #expect(groupName == "Gemini Models")
        #expect(threshold == 25)
    }

    @Test("reports only the most severe threshold when several are crossed at once")
    func reportsMostSevere() {
        let alerts = QuotaAlertEvaluator.alerts(
            previous: report(fraction: 0.5), current: report(fraction: 0), policy: defaultPolicy
        )

        guard case .thresholdCrossed(_, _, let threshold) = alerts.first else {
            Issue.record("Expected a threshold alert, got \(alerts)")
            return
        }
        #expect(threshold == 0)
    }

    @Test("stays silent while staying below a threshold or when it is disabled in the policy")
    func noRepeatAlerts() {
        let staysLow = QuotaAlertEvaluator.alerts(
            previous: report(fraction: 0.08), current: report(fraction: 0.05), policy: defaultPolicy
        )
        let thresholdOff = QuotaAlertEvaluator.alerts(
            previous: report(fraction: 0.30), current: report(fraction: 0.24),
            policy: QuotaAlertPolicy(thresholds: [10], notifyOnReset: true)
        )

        #expect(staysLow.isEmpty)
        #expect(thresholdOff.isEmpty)
    }

    @Test("alerts on reset when the window moves forward and quota comes back")
    func detectsReset() {
        let alerts = QuotaAlertEvaluator.alerts(
            previous: report(fraction: 0), current: report(fraction: 1, resetTime: nextWeek), policy: defaultPolicy
        )

        guard case .reset = alerts.first else {
            Issue.record("Expected a reset alert, got \(alerts)")
            return
        }
        #expect(alerts.count == 1)
    }

    @Test("ignores resets when reset notifications are off")
    func resetOff() {
        let alerts = QuotaAlertEvaluator.alerts(
            previous: report(fraction: 0), current: report(fraction: 1, resetTime: nextWeek),
            policy: QuotaAlertPolicy(thresholds: [25, 10, 0], notifyOnReset: false)
        )

        #expect(alerts.isEmpty)
    }

    @Test("does not call a partial recovery of a rolling window a reset")
    func partialRecoveryIsNotReset() {
        let alerts = QuotaAlertEvaluator.alerts(
            previous: report(fraction: 0.40), current: report(fraction: 0.45, resetTime: nextWeek), policy: defaultPolicy
        )

        #expect(alerts.isEmpty)
    }

    @Test("stays silent when quota comes back and reset notifications are off")
    func risingQuotaWithoutResetAlerts() {
        let alerts = QuotaAlertEvaluator.alerts(
            previous: report(fraction: 0.05), current: report(fraction: 0.6, resetTime: nextWeek),
            policy: QuotaAlertPolicy(thresholds: [25, 10, 0], notifyOnReset: false)
        )

        #expect(alerts.isEmpty)
    }

    @Test("evaluates each group independently")
    func multipleGroups() throws {
        let previous = try QuotaDecoder.decodeReport(from: Data(contentsOf: #require(
            Bundle.module.url(forResource: "quota-partial", withExtension: "json", subdirectory: "Fixtures")
        )))
        let current = try QuotaDecoder.decodeReport(from: Data(contentsOf: #require(
            Bundle.module.url(forResource: "quota-live", withExtension: "json", subdirectory: "Fixtures")
        )))

        let alerts = QuotaAlertEvaluator.alerts(previous: previous, current: current, policy: defaultPolicy)

        let groups = alerts.compactMap { alert -> String? in
            guard case .thresholdCrossed(let groupName, _, 0) = alert else { return nil }
            return groupName
        }
        #expect(Set(groups) == ["Gemini Models", "Claude and GPT models"])
    }

    @Test("ignores disabled, unknown and unmatched buckets")
    func ignoresUnusableBuckets() {
        let cases: [(QuotaReport, QuotaReport)] = [
            (report(fraction: 1, disabled: true), report(fraction: 0)),
            (report(fraction: 0.5), report(fraction: nil)),
            (report(fraction: 0.5, groupName: "Other"), report(fraction: 0)),
        ]

        for (previous, current) in cases {
            #expect(QuotaAlertEvaluator.alerts(previous: previous, current: current, policy: defaultPolicy).isEmpty)
        }
    }
}
