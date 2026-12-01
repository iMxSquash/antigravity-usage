import Foundation
import Observation
import QuotaKit

enum MenuBarStyle: String, CaseIterable, Identifiable {
    case iconAndPercent
    case iconOnly
    case percentOnly

    var id: String { rawValue }
}

/// Which limit window the menu bar follows.
enum MenuBarWindow: String, CaseIterable, Identifiable {
    case mostConstrained
    case fiveHour
    case weekly

    var id: String { rawValue }

    /// Nil follows every window.
    var quotaWindow: QuotaWindow? {
        switch self {
        case .mostConstrained: nil
        case .fiveHour: .fiveHour
        case .weekly: .weekly
        }
    }
}

/// User preferences, persisted in UserDefaults. Every property writes through on change.
@MainActor
@Observable
final class AppSettings {
    /// Refresh intervals offered in Settings.
    static let refreshOptionsInMinutes = [1, 2, 5, 10, 15, 30]
    private static let secondsPerMinute: Double = 60
    /// Thresholds offered in the Notifications settings, in remaining percent.
    static let availableThresholds = [25, 10, 0]

    private enum Key {
        static let refreshInterval = "refreshInterval"
        static let menuBarGroup = "menuBarGroup"
        static let menuBarWindow = "menuBarWindow"
        static let showsTimeMarkerInMenuBar = "showsTimeMarkerInMenuBar"
        static let panelGroup = "panelGroup"
        static let autoStartGroups = "autoStartGroups"
        static let autoStartLastAttempt = "autoStartLastAttempt"
        static let autoStartStatus = "autoStartStatus"
        static let menuBarStyle = "menuBarStyle"
        static let showsUsedPercent = "showsUsedPercent"
        static let usesStatusColors = "usesStatusColors"
        static let notificationsEnabled = "notificationsEnabled"
        static let alertThresholds = "alertThresholds"
        static let notifyOnReset = "notifyOnReset"
    }

    private static let defaultRefreshInterval: Double = 300

    @ObservationIgnored private let defaults: UserDefaults

    /// Seconds between two automatic refreshes.
    var refreshInterval: Double {
        didSet { persist(refreshInterval, forKey: Key.refreshInterval) }
    }

    /// Group shown in the menu bar; nil means the most constrained limit across all groups.
    var menuBarGroup: String? {
        didSet { persist(menuBarGroup, forKey: Key.menuBarGroup) }
    }

    /// Limit window shown in the menu bar, within `menuBarGroup`.
    var menuBarWindow: MenuBarWindow {
        didSet { persist(menuBarWindow.rawValue, forKey: Key.menuBarWindow) }
    }

    /// Mark on the menu bar ring how much of the window's time has elapsed.
    var showsTimeMarkerInMenuBar: Bool {
        didSet { persist(showsTimeMarkerInMenuBar, forKey: Key.showsTimeMarkerInMenuBar) }
    }

    /// Group shown in the panel; nil or a group missing from the report falls back to the first group.
    var panelGroup: String? {
        didSet { persist(panelGroup, forKey: Key.panelGroup) }
    }

    /// Groups whose 5-hour session is started automatically. Off for every group by default:
    /// each start spends a little of that group's quota.
    var autoStartGroups: Set<String> {
        didSet { persist(autoStartGroups.sorted(), forKey: Key.autoStartGroups) }
    }

    /// Last auto-start attempt per group, persisted so the cooldown also holds across restarts.
    var autoStartLastAttempt: [String: Date] {
        didSet { persist(autoStartLastAttempt, forKey: Key.autoStartLastAttempt) }
    }

    /// Last auto-start outcome per group, shown in Settings.
    var autoStartStatus: [String: String] {
        didSet { persist(autoStartStatus, forKey: Key.autoStartStatus) }
    }

    var menuBarStyle: MenuBarStyle {
        didSet { persist(menuBarStyle.rawValue, forKey: Key.menuBarStyle) }
    }

    /// Show used percent instead of remaining percent, in the text, the ring and the bars.
    var showsUsedPercent: Bool {
        didSet { persist(showsUsedPercent, forKey: Key.showsUsedPercent) }
    }

    /// Tint the menu bar item by quota level instead of the adaptive monochrome template.
    var usesStatusColors: Bool {
        didSet { persist(usesStatusColors, forKey: Key.usesStatusColors) }
    }

    var notificationsEnabled: Bool {
        didSet { persist(notificationsEnabled, forKey: Key.notificationsEnabled) }
    }

    var alertThresholds: Set<Int> {
        didSet { persist(alertThresholds.sorted(), forKey: Key.alertThresholds) }
    }

    var notifyOnReset: Bool {
        didSet { persist(notifyOnReset, forKey: Key.notifyOnReset) }
    }

    /// Interface language code, or nil to follow the system. Stored as the app's own `AppleLanguages`,
    /// which macOS reads at launch to pick the localization.
    var languageCode: String? {
        didSet { persist(languageCode.map { [$0] }, forKey: AppLanguage.preferenceKey) }
    }

    /// Path to a specific CLI binary; empty means auto-detect. Shares its key with `CLILocator`.
    var cliPathOverride: String {
        didSet { persist(effectiveCLIOverride, forKey: CLILocator.overrideDefaultsKey) }
    }

    /// Demo mode (screenshots) must never change the user's real preferences, such as leaving auto-start on.
    private func persist(_ value: Any?, forKey key: String) {
        guard !DemoData.isEnabled else { return }
        defaults.set(value, forKey: key)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedInterval = defaults.double(forKey: Key.refreshInterval)
        // Snapped to an offered option, so the interval Settings shows is always the one in use
        // (older builds stored any minute from 1 to 30).
        refreshInterval = storedInterval > 0 ? Self.nearestOption(to: storedInterval) : Self.defaultRefreshInterval
        menuBarGroup = defaults.string(forKey: Key.menuBarGroup)
        menuBarWindow = defaults.string(forKey: Key.menuBarWindow).flatMap(MenuBarWindow.init(rawValue:)) ?? .mostConstrained
        showsTimeMarkerInMenuBar = defaults.bool(forKey: Key.showsTimeMarkerInMenuBar)
        panelGroup = defaults.string(forKey: Key.panelGroup)
        // Demo mode starts with auto-start off and no saved outcome, so screenshots never show real state.
        let isDemo = DemoData.isEnabled
        autoStartGroups = isDemo ? [] : Set(defaults.stringArray(forKey: Key.autoStartGroups) ?? [])
        autoStartLastAttempt = isDemo ? [:] : defaults.dictionary(forKey: Key.autoStartLastAttempt) as? [String: Date] ?? [:]
        autoStartStatus = isDemo ? [:] : defaults.dictionary(forKey: Key.autoStartStatus) as? [String: String] ?? [:]
        menuBarStyle = defaults.string(forKey: Key.menuBarStyle).flatMap(MenuBarStyle.init(rawValue:)) ?? .iconAndPercent
        showsUsedPercent = defaults.bool(forKey: Key.showsUsedPercent)
        usesStatusColors = defaults.bool(forKey: Key.usesStatusColors)
        notificationsEnabled = defaults.bool(forKey: Key.notificationsEnabled)
        let storedThresholds = defaults.array(forKey: Key.alertThresholds) as? [Int]
        alertThresholds = Set(storedThresholds ?? Self.availableThresholds)
        notifyOnReset = defaults.object(forKey: Key.notifyOnReset) as? Bool ?? true
        // Only the app's own domain: `defaults.stringArray` would also return the system-wide value. Matched
        // against the shipped languages, since `defaults write` or macOS may store a regional code like fr-FR.
        let appDomain = Bundle.main.bundleIdentifier.flatMap(defaults.persistentDomain(forName:))
        languageCode = (appDomain?[AppLanguage.preferenceKey] as? [String]).flatMap { stored in
            Bundle.preferredLocalizations(from: AppLanguage.available, forPreferences: stored).first
        }
        // Shown as ~/...: paths saved by older builds may still hold the full home folder.
        cliPathOverride = defaults.string(forKey: CLILocator.overrideDefaultsKey)
            .map { ($0 as NSString).abbreviatingWithTildeInPath } ?? ""
    }

    /// The override as `CLILocator` expects it: nil when auto-detect is wanted.
    var effectiveCLIOverride: String? {
        let trimmed = cliPathOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func nearestOption(to seconds: Double) -> Double {
        let minutes = seconds / secondsPerMinute
        let nearest = refreshOptionsInMinutes.min { abs(Double($0) - minutes) < abs(Double($1) - minutes) }
        return Double(nearest ?? refreshOptionsInMinutes[0]) * secondsPerMinute
    }

    var alertPolicy: QuotaAlertPolicy {
        QuotaAlertPolicy(thresholds: alertThresholds, notifyOnReset: notifyOnReset)
    }

    /// Percent to display for a bucket, honoring the remaining/used preference.
    func displayedPercent(for bucket: QuotaBucket) -> Int? {
        guard let remaining = bucket.remainingPercent else { return nil }
        return showsUsedPercent ? 100 - remaining : remaining
    }
}
