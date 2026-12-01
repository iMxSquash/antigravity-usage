import Foundation

/// Decides when to start a group's 5-hour session window by sending a tiny prompt, as Claude Usage
/// Tracker does for Claude. Whether Antigravity's window starts on first use is not documented, so the
/// rule only fires on a signal visible in the data: an untouched window without a reset time. If the
/// CLI always reports a reset time, the rule never fires and nothing is spent.
public enum SessionAutoStart {
    public static func shouldStart(_ group: QuotaGroup) -> Bool {
        guard let weekly = group.bucket(for: .weekly),
              let session = group.bucket(for: .fiveHour),
              !weekly.isDisabled, (weekly.remainingFraction ?? 0) > 0,
              !session.isDisabled, session.remainingFraction == 1, session.resetTime == nil
        else { return false }
        return true
    }

    /// After a prompt, a running window shows up as a reset time on the 5-hour bucket.
    public static func windowStarted(_ group: QuotaGroup) -> Bool {
        group.bucket(for: .fiveHour)?.resetTime != nil
    }
}

extension QuotaGroup {
    public func bucket(for window: QuotaWindow) -> QuotaBucket? {
        buckets.first { $0.window == window }
    }
}

public struct ModelInfo: Equatable, Sendable {
    public let id: String
    public let displayName: String

    public init(id: String, displayName: String) {
        self.id = id
        self.displayName = displayName
    }
}

public enum ModelCatalog {
    /// Cheapest families first: quota is consumed in proportion to token cost.
    private static let cheapFamilies = ["flash", "gpt-oss", "hydrogen", "haiku", "sonnet"]
    private static let effortOrder = ["low", "medium", "high", "xhigh"]

    /// Parses `antigravity models` output: one `id<TAB>Display Name` per line, other lines ignored.
    public static func parse(_ output: String) -> [ModelInfo] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 2, !fields[0].isEmpty, !fields[1].isEmpty else { return nil }
            return ModelInfo(id: fields[0], displayName: fields[1])
        }
    }

    /// The cheapest model that belongs to the group, judged by the group's own "Models within this
    /// group: ..." description, so a renamed or regrouped model is never guessed from memory.
    public static func cheapestModel(for group: QuotaGroup, in models: [ModelInfo]) -> ModelInfo? {
        models
            .filter { group.detail.localizedCaseInsensitiveContains(baseName($0.displayName)) }
            .min { rank($0) < rank($1) }
    }

    /// "Gemini 3.8 Flash (Low)" -> "Gemini 3.8 Flash".
    private static func baseName(_ displayName: String) -> String {
        guard let parenthesis = displayName.firstIndex(of: "(") else { return displayName }
        return displayName[..<parenthesis].trimmingCharacters(in: .whitespaces)
    }

    private static func rank(_ model: ModelInfo) -> (Int, Int) {
        let id = model.id.lowercased()
        let family = cheapFamilies.firstIndex { id.contains($0) } ?? cheapFamilies.count
        let effort = effortOrder.firstIndex { id.hasSuffix("-\($0)") } ?? effortOrder.count
        return (family, effort)
    }
}
