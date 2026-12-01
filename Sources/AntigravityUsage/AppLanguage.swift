import AppKit

/// The interface language. macOS picks an app's localization once, at launch, from the `AppleLanguages`
/// preference (the app's own value first, then the system's), so a change applies after a relaunch.
enum AppLanguage {
    static let preferenceKey = "AppleLanguages"
    private static let baseLocalization = "Base"
    private static let fallbackLanguage = "en"
    private static let appBundleExtension = "app"

    /// Languages the app ships, from the compiled catalog (`en.lproj`, `fr.lproj`...).
    /// Deduplicated: `Bundle.localizations` lists each language twice, once from its `.lproj` folder
    /// and once from `CFBundleLocalizations` in Info.plist.
    static var available: [String] {
        Set(Bundle.main.localizations).subtracting([baseLocalization]).sorted()
    }

    /// The language the interface is shown in right now.
    static var current: String {
        let localization = Bundle.main.preferredLocalizations.first ?? fallbackLanguage
        return localization == baseLocalization ? fallbackLanguage : localization
    }

    /// The shipped language macOS would pick from the system preferences alone, ignoring the app's override.
    static var systemDefault: String {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
        let preferences = global?[preferenceKey] as? [String] ?? Locale.preferredLanguages
        return Bundle.preferredLocalizations(from: available, forPreferences: preferences).first ?? fallbackLanguage
    }

    /// Each language named in itself ("English", "Français"), as language menus usually do.
    static func nativeName(_ code: String) -> String {
        let name = Locale(identifier: code).localizedString(forLanguageCode: code) ?? code
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// Whether the chosen language (nil = follow the system) differs from the one this launch uses.
    /// A language forced on the command line (`-AppleLanguages "(en)"`) wins over both, so no restart applies.
    static func needsRestart(for choice: String?) -> Bool {
        // Demo mode saves nothing, so a restart would come back in the same language (and leave demo mode).
        guard !isForcedAtLaunch, !DemoData.isEnabled else { return false }
        return (choice ?? systemDefault) != current
    }

    private static var isForcedAtLaunch: Bool {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[preferenceKey] != nil
    }

    /// Only a real `.app` can be reopened; under `swift run` the executable has no bundle to relaunch.
    static var canRelaunch: Bool {
        Bundle.main.bundleURL.pathExtension == appBundleExtension
    }

    /// Opens a fresh instance, then quits this one once the new one has started. If the bundle cannot be
    /// reopened (moved or deleted since launch), this instance stays open and reports why.
    static func relaunch(onFailure: @escaping @MainActor @Sendable (String) -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            let message = error?.localizedDescription
            Task { @MainActor in
                guard let message else {
                    NSApp.terminate(nil)
                    return
                }
                onFailure(message)
            }
        }
    }
}
