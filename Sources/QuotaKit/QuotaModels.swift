import Foundation

/// The refresh window a quota bucket belongs to.
public enum QuotaWindow: Equatable, Sendable {
    case weekly
    case fiveHour
    case other(String)

    init(rawValue: String) {
        switch rawValue {
        case "weekly": self = .weekly
        case "5h": self = .fiveHour
        default: self = .other(rawValue)
        }
    }
}

public struct QuotaBucket: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let detail: String
    public let window: QuotaWindow
    /// Share of the limit still available, from 0 to 1. Nil when the CLI reports no value,
    /// which must never be read as an exhausted quota.
    public let remainingFraction: Double?
    /// Absent when the bucket is disabled.
    public let resetTime: Date?
    /// A disabled bucket does not currently apply; its fraction is meaningless.
    public let isDisabled: Bool

    public init(
        id: String,
        name: String,
        detail: String,
        window: QuotaWindow,
        remainingFraction: Double?,
        resetTime: Date?,
        isDisabled: Bool
    ) {
        self.id = id
        self.name = name
        self.detail = detail
        self.window = window
        self.remainingFraction = remainingFraction
        self.resetTime = resetTime
        self.isDisabled = isDisabled
    }

    /// The fraction limited to 0...1, since the CLI value is not guaranteed to stay in range.
    public var clampedFraction: Double? {
        remainingFraction.map { min(max($0, 0), 1) }
    }

    /// Whole percent remaining, rounded down so a nearly exhausted limit never reads as full.
    public var remainingPercent: Int? {
        clampedFraction.map { Int(($0 * 100).rounded(.down)) }
    }
}

public struct QuotaGroup: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let detail: String
    public let buckets: [QuotaBucket]

    public init(name: String, detail: String, buckets: [QuotaBucket]) {
        self.name = name
        self.detail = detail
        self.buckets = buckets
    }

    /// The enabled bucket with the least quota left: the one that will block usage first.
    public var limitingBucket: QuotaBucket? {
        QuotaBucket.mostConstrained(in: buckets)
    }
}

extension QuotaBucket {
    /// Among enabled buckets with a known fraction, the one with the least quota left.
    public static func mostConstrained(in buckets: [QuotaBucket]) -> QuotaBucket? {
        buckets
            .filter { !$0.isDisabled && $0.remainingFraction != nil }
            .min { ($0.remainingFraction ?? 0) < ($1.remainingFraction ?? 0) }
    }
}

extension QuotaReport {
    /// The most constrained enabled bucket across all groups.
    public var limitingBucket: QuotaBucket? {
        QuotaBucket.mostConstrained(in: groups.compactMap(\.limitingBucket))
    }
}

public struct QuotaReport: Equatable, Sendable {
    public let summary: String
    public let groups: [QuotaGroup]

    public init(summary: String, groups: [QuotaGroup]) {
        self.summary = summary
        self.groups = groups
    }
}

public struct Credits: Equatable, Sendable {
    public let remaining: Double
    public let upgradeURL: URL?

    public init(remaining: Double, upgradeURL: URL?) {
        self.remaining = remaining
        self.upgradeURL = upgradeURL
    }
}
