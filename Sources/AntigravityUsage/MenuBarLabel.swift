import QuotaKit
import SwiftUI

/// Menu bar item: a quota ring and/or the headline percent, as chosen in Settings.
struct MenuBarLabel: View {
    let store: QuotaStore
    let settings: AppSettings
    /// Overrides the saved style, so the style tiles in Settings can preview each one.
    var style: MenuBarStyle?

    private static let spacing: CGFloat = 4
    /// The elapsed tick moves by whole percents: at most every 3 minutes for a 5-hour window.
    private static let clockTick: TimeInterval = 60
    private static let fullPercent = 100.0

    /// Advanced by a task rather than a TimelineView, which may not tick in a menu bar label.
    @State private var now = Date()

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
        .task(id: settings.showsTimeMarkerInMenuBar) {
            // Only ticks when the marker is shown: otherwise the image never changes between refreshes.
            guard settings.showsTimeMarkerInMenuBar else { return }
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(Self.clockTick))
            }
        }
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
            Image(nsImage: QuotaRingImage.image(
                remainingPercent: headline?.remainingPercent,
                showsUsed: settings.showsUsedPercent,
                elapsedPercent: elapsedPercent,
                isColored: settings.usesStatusColors
            ))
        }
    }

    /// Only while the ring and its tick are shown.
    private var elapsedPercent: Int? {
        guard showsIcon, settings.showsTimeMarkerInMenuBar, let fraction = headline?.elapsedFraction(at: now) else { return nil }
        return Int((fraction * Self.fullPercent).rounded())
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
        let quota = settings.showsUsedPercent
            ? String(localized: "Antigravity quota, \(displayedPercent) percent used", comment: "VoiceOver, menu bar item")
            : String(localized: "Antigravity quota, \(displayedPercent) percent left", comment: "VoiceOver, menu bar item")
        guard let elapsedPercent else { return quota }
        let elapsed = String(localized: "\(elapsedPercent) percent of the window elapsed", comment: "VoiceOver, time elapsed in the quota window")
        return [quota, elapsed].joined(separator: ", ")
    }
}
