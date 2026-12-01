import QuotaKit
import SwiftUI

/// Menu bar item: a quota ring and/or the headline percent, as chosen in Settings.
struct MenuBarLabel: View {
    let store: QuotaStore
    let settings: AppSettings
    /// Overrides the saved style, so the style tiles in Settings can preview each one.
    var style: MenuBarStyle?

    private static let spacing: CGFloat = 4

    var body: some View {
        HStack(spacing: Self.spacing) {
            if showsIcon {
                icon
            }
            if showsPercent, let percent = displayedPercent {
                Text("\(percent)%")
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var activeStyle: MenuBarStyle {
        style ?? settings.menuBarStyle
    }

    private var showsIcon: Bool {
        switch activeStyle {
        case .iconAndPercent, .iconOnly: true
        // Without a percent to show, the ring keeps the item from disappearing from the menu bar.
        case .percentOnly: displayedPercent == nil
        }
    }

    private var showsPercent: Bool {
        activeStyle != .iconOnly
    }

    @ViewBuilder
    private var icon: some View {
        if isUnavailable {
            // Stays a template symbol: none of the quota status colors describes an error.
            Image(systemName: "exclamationmark.triangle")
        } else {
            // The arc follows the remaining share whatever the used/remaining text setting.
            Image(nsImage: QuotaRingImage.image(
                remainingPercent: headline?.remainingPercent,
                isColored: settings.usesStatusColors
            ))
        }
    }

    private var headline: QuotaBucket? {
        store.headlineBucket
    }

    private var displayedPercent: Int? {
        headline.flatMap(settings.displayedPercent(for:))
    }

    private var isUnavailable: Bool {
        store.errorMessage != nil && store.report == nil
    }

    private var accessibilityText: String {
        if isUnavailable { return String(localized: "Antigravity quota, unavailable", comment: "VoiceOver, menu bar item") }
        if store.report == nil { return String(localized: "Antigravity quota, loading", comment: "VoiceOver, menu bar item") }
        guard let displayedPercent else {
            return String(localized: "Antigravity quota, no active limit", comment: "VoiceOver, menu bar item")
        }
        return settings.showsUsedPercent
            ? String(localized: "Antigravity quota, \(displayedPercent) percent used", comment: "VoiceOver, menu bar item")
            : String(localized: "Antigravity quota, \(displayedPercent) percent left", comment: "VoiceOver, menu bar item")
    }
}
