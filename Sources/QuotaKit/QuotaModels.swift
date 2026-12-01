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

    /// Length of one window, when known: the CLI does not report it, and other windows have no fixed length.
    public var duration: TimeInterval? {
        switch self {
        case .fiveHour: 5 * Self.secondsPerHour
        case .weekly: 7 * Self.secondsPerDay
        case .other: nil
        }
    }

    private static let secondsPerHour: TimeInterval = 3_600
    private static let secondsPerDay: TimeInterval = 86_400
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

    /// Share of the current window already elapsed at `now`, from 0 to 1, derived from the reset time.
    /// Nil when the bucket is disabled, has no reset time or its window has no known length.
    public func elapsedFraction(at now: Date) -> Double? {
        guard !isDisabled, let resetTime, let duration = window.duration else { return nil }
        let timeLeft = resetTime.timeIntervalSince(now)
        return min(max(1 - timeLeft / duration, 0), 1)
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
    /// The most constrained enabled bucket of `window` (any window when nil), in the group named `groupName`,
    /// or across all groups when it is nil or missing. Falls back to every window of those groups when the
    /// chosen one has no active bucket: the CLI pauses the 5-hour window while the weekly limit is reached,
    /// and that blocked quota must not read as "no data".
    public func headlineBucket(groupName: String?, window: QuotaWindow?) -> QuotaBucket? {
        let chosenGroup = groupName.flatMap { name in groups.first { $0.name == name } }
        let buckets = (chosenGroup.map { [$0] } ?? groups).flatMap(\.buckets)
        let inWindow = window.map { window in buckets.filter { $0.window == window } } ?? buckets
        return QuotaBucket.mostConstrained(in: inWindow) ?? QuotaBucket.mostConstrained(in: buckets)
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
