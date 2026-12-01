import Foundation

/// Something worth a user notification, found by comparing two consecutive reports.
public enum QuotaAlert: Equatable, Sendable {
    /// Remaining quota dropped to or below `threshold` percent since the previous report.
    case thresholdCrossed(groupName: String, bucket: QuotaBucket, threshold: Int)
    /// The bucket's window rolled over and quota came back.
    case reset(groupName: String, bucket: QuotaBucket)
}

public struct QuotaAlertPolicy: Equatable, Sendable {
    /// Remaining-percent levels that trigger an alert when crossed downward, e.g. [25, 10, 0].
    public var thresholds: Set<Int>
    public var notifyOnReset: Bool

    public init(thresholds: Set<Int>, notifyOnReset: Bool) {
        self.thresholds = thresholds
        self.notifyOnReset = notifyOnReset
    }
}

public enum QuotaAlertEvaluator {
    /// A reset means the full limit is back; a partial rise is just a rolling window moving on.
    private static let fullPercent = 100
    /// Unit separator: cannot appear in a group name or bucket id, so keys never collide.
    private static let keySeparator = "\u{1F}"

    /// Alerts only fire on a change between two known reports, so launching the app never notifies.
    public static func alerts(
        previous: QuotaReport?,
        current: QuotaReport,
        policy: QuotaAlertPolicy
    ) -> [QuotaAlert] {
        guard let previous else { return [] }
        let previousBuckets = Dictionary(
            previous.groups.flatMap { group in group.buckets.map { (key(group.name, $0), $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        return current.groups.flatMap { group in
            group.buckets.compactMap { bucket -> QuotaAlert? in
                guard let before = previousBuckets[key(group.name, bucket)] else { return nil }
                return alert(groupName: group.name, before: before, after: bucket, policy: policy)
            }
        }
    }

    private static func alert(
        groupName: String,
        before: QuotaBucket,
        after: QuotaBucket,
        policy: QuotaAlertPolicy
    ) -> QuotaAlert? {
        guard !before.isDisabled, !after.isDisabled,
              let percentBefore = before.remainingPercent,
              let percentAfter = after.remainingPercent
        else { return nil }

        if policy.notifyOnReset, hasReset(before: before, after: after) {
            return .reset(groupName: groupName, bucket: after)
        }
        // When several thresholds are crossed at once, only the most severe one is worth a notification.
        let crossed = policy.thresholds.filter { percentBefore > $0 && percentAfter <= $0 }
        guard let threshold = crossed.min() else { return nil }
        return .thresholdCrossed(groupName: groupName, bucket: after, threshold: threshold)
    }

    /// A reset moves the window's end forward and gives quota back; either alone can be noise.
    private static func hasReset(before: QuotaBucket, after: QuotaBucket) -> Bool {
        guard let resetBefore = before.resetTime,
              let resetAfter = after.resetTime,
              let fractionBefore = before.remainingFraction,
              let fractionAfter = after.remainingFraction
        else { return false }
        return resetAfter > resetBefore && fractionAfter > fractionBefore && after.remainingPercent == fullPercent
    }

    private static func key(_ groupName: String, _ bucket: QuotaBucket) -> String {
        groupName + keySeparator + bucket.id
    }
}
