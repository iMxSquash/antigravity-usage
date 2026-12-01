import AppKit

/// The standard macOS About panel, with the app's credits.
@MainActor
enum AboutPanel {
    private static let appName = "Antigravity Usage"
    /// `swift run` has no Info.plist, hence the fallback.
    private static let fallbackVersion = "dev"
    private static let inspirationTitle = String(
        localized: "Claude Usage Tracker by Hamed Elfayome",
        comment: "About panel link text: a project name and its author"
    )
    private static let inspirationURL = URL(string: "https://github.com/hamed-elfayome/Claude-Usage-Tracker")
    /// Interpolates the same `inspirationTitle` that `credits` searches for, so the link range is found in every language.
    private static let creditsText = String(
        localized: "Inspired by \(inspirationTitle) (MIT). Not affiliated with Google. The Antigravity mark is a Google trademark, used for this personal build only.",
        comment: "About panel credits; the argument is the linked project name and author"
    )

    static func show() {
        // A menu bar only app is never frontmost on its own; without this the panel opens behind other windows.
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: appName,
            .applicationVersion: version,
            // The bundle sets the build number to the version, which would print it twice.
            .version: "",
            .credits: credits,
        ])
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? fallbackVersion
    }

    /// The label color is explicit: attributed strings default to black, which disappears in dark mode.
    private static var credits: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let text = NSMutableAttributedString(string: creditsText, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ])
        let linkRange = (creditsText as NSString).range(of: inspirationTitle)
        if let inspirationURL, linkRange.location != NSNotFound {
            text.addAttribute(.link, value: inspirationURL, range: linkRange)
        }
        return text
    }
}
