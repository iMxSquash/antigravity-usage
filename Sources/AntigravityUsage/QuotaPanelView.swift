import AppKit
import QuotaKit
import SwiftUI

/// Motion shared by the quota rows: value changes after a refresh, never an entrance.
private enum QuotaMotion {
    /// Critically damped: the bar and the digits settle on the new value without overshoot,
    /// since an overshoot would briefly show a quota that does not exist. At most 300 ms: this is
    /// a glanceable readout, so it should stay crisp.
    static let valueChange = Animation.spring(duration: 0.3, bounce: 0)
}

/// The window shown when the menu bar item is clicked, laid out like the system's menu bar panels.
struct QuotaPanelView: View {
    let store: QuotaStore
    let settings: AppSettings
    let updater: AppUpdater

    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let width: CGFloat = 300
    private static let contentPadding: CGFloat = 14
    private static let blockSpacing: CGFloat = 12
    private static let rowSpacing: CGFloat = 8
    /// Insets the menu rows less than the content, so their hover highlight nearly spans the panel like a menu's.
    private static let footerPadding: CGFloat = 5
    /// Keeps the icon-only refresh button at the 24 pt minimum target.
    private static let refreshButtonSize: CGFloat = 24
    /// Reset countdowns only need minute precision.
    private static let clockTick: TimeInterval = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TimelineView(.periodic(from: .now, by: Self.clockTick)) { context in
                VStack(alignment: .leading, spacing: Self.blockSpacing) {
                    header
                    content(now: context.date)
                }
            }
            .padding(Self.contentPadding)
            Divider()
                .padding(.horizontal, Self.contentPadding)
            footer
                .padding(Self.footerPadding)
        }
        .frame(width: Self.width)
        .task { await store.refreshIfStale() }
    }

    private var header: some View {
        HStack(spacing: Self.rowSpacing) {
            Text(verbatim: "Antigravity")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            // Disabled rather than removed while refreshing, so keyboard focus is not lost.
            Button {
                Task { await store.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    // Neutral like system panel controls, at full contrast rather than the accent.
                    .foregroundStyle(.primary)
                    // The arrow itself turns while the CLI runs. Under Reduce Motion it pulses
                    // (opacity only) instead, so the refresh still shows without movement.
                    .symbolEffect(.rotate, isActive: store.isRefreshing && !reduceMotion)
                    .symbolEffect(.pulse, isActive: store.isRefreshing && reduceMotion)
                    .frame(width: Self.refreshButtonSize, height: Self.refreshButtonSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("r")
            .disabled(store.isRefreshing)
            .accessibilityLabel(store.isRefreshing ? "Refreshing" : "Refresh")
            .help("Refresh")
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if let report = store.report {
            if let errorMessage = store.errorMessage {
                ErrorBanner(message: errorMessage, isRefreshing: store.isRefreshing, retry: retry)
            }
            if let group = selectedGroup(in: report) {
                if report.groups.count > 1 {
                    groupPicker(report.groups, selected: group)
                }
                GroupSection(group: group, settings: settings, now: now)
                    // New identity per group, so switching groups never animates one group's values into another's.
                    .id(group.name)
            } else {
                Text("No limits reported")
                    .font(.callout)
            }
            if let credits = store.credits {
                CreditsRow(credits: credits)
            }
        } else if let errorMessage = store.errorMessage {
            ErrorState(message: errorMessage, isRefreshing: store.isRefreshing, retry: retry)
        } else {
            HStack(spacing: Self.rowSpacing) {
                ProgressView().controlSize(.small)
                Text("Loading quota\u{2026}")
                    .font(.callout)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let release = updater.available {
                // Kept in place while installing, so the row the user clicked does not jump away.
                MenuRow(updater.isInstalling ? "Installing Update\u{2026}" : "Update to Version \(release.version)", action: updater.install)
                    .disabled(updater.isInstalling)
                if let errorMessage = updater.errorMessage {
                    WarningLabel(errorMessage)
                        .font(.callout)
                        .padding(.horizontal, Self.contentPadding - Self.footerPadding)
                        .padding(.vertical, Self.footerPadding)
                }
            }
            MenuRow("About Antigravity Usage", action: AboutPanel.show)
            MenuRow("Antigravity Usage Settings\u{2026}", shortcut: "\u{2318},") {
                openSettings()
                // A menu bar only app is never frontmost on its own; without this the window opens behind others.
                NSApp.activate()
            }
            .keyboardShortcut(",")
            Divider()
                .padding(.horizontal, Self.contentPadding - Self.footerPadding)
                .padding(.vertical, Self.footerPadding)
            MenuRow("Quit Antigravity Usage", shortcut: "\u{2318}Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        // The error appears after an asynchronous download; VoiceOver users would not otherwise learn about it.
        .onChange(of: updater.errorMessage) { _, message in
            guard let message else { return }
            AccessibilityNotification.Announcement(message).post()
        }
    }

    private func selectedGroup(in report: QuotaReport) -> QuotaGroup? {
        report.groups.first { $0.name == settings.panelGroup } ?? report.groups.first
    }

    /// Bound to the group actually shown, so a stale saved name never leaves the picker without a selection.
    private func groupPicker(_ groups: [QuotaGroup], selected: QuotaGroup) -> some View {
        Picker("Model group", selection: Binding { selected.name } set: { settings.panelGroup = $0 }) {
            ForEach(groups) { group in
                Text(group.shortName).tag(group.name)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private func retry() {
        Task { await store.refresh() }
    }
}

/// The selected group's limits, the 5-hour session first, then the weekly one.
private struct GroupSection: View {
    let group: QuotaGroup
    let settings: AppSettings
    let now: Date

    private static let spacing: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            if group.buckets.isEmpty {
                Text("No limits reported")
                    .font(.callout)
            }
            ForEach(sortedBuckets) { bucket in
                BucketRow(bucket: bucket, groupName: group.name, settings: settings, now: now)
            }
        }
    }

    private var sortedBuckets: [QuotaBucket] {
        group.buckets.sorted { $0.displayOrder < $1.displayOrder }
    }
}

/// One limit: title and percent, a thin bar, and when it resets (or why it does not apply).
private struct BucketRow: View {
    let bucket: QuotaBucket
    let groupName: String
    let settings: AppSettings
    let now: Date

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let spacing: CGFloat = 5
    private static let iconSpacing: CGFloat = 4
    /// Disabled or unknown: the bar is dimmed so it does not read like an exhausted limit at 0%.
    private static let inactiveBarOpacity = 0.4
    private static let fullPercent = 100.0

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            HStack(alignment: .firstTextBaseline) {
                Text(bucket.panelTitle)
                Spacer()
                status
            }
            // The same share as the percent text, remaining or used, so the fill can be compared with the time marker.
            QuotaBar(fraction: barFraction, tint: barTint, elapsedFraction: bucket.elapsedFraction(at: now))
            .opacity(isInactive ? Self.inactiveBarOpacity : 1)
            .animation(valueAnimation, value: barFraction)
            if let caption {
                // Never truncated: for an inactive limit the useful part (when the weekly limit refreshes) comes last.
                Text(caption)
                    .font(.subheadline)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private var status: some View {
        if bucket.isDisabled {
            Text("Not active")
                .font(.subheadline.weight(.medium))
        } else if let displayed = settings.displayedPercent(for: bucket) {
            HStack(alignment: .firstTextBaseline, spacing: Self.iconSpacing) {
                if bucket.level == .exhausted {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                }
                // One sentence, not "42%" + "used": French agrees "utilisé" in number.
                Group {
                    if settings.showsUsedPercent {
                        Text("\(displayed)% used")
                    } else {
                        Text("\(displayed)%")
                    }
                }
                .fontWeight(.semibold)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(displayed)))
                .animation(valueAnimation, value: displayed)
            }
        } else {
            Text("No data")
                .font(.subheadline.weight(.medium))
        }
    }

    /// Nil under Reduce Motion, so new values appear at once.
    private var valueAnimation: Animation? {
        reduceMotion ? nil : QuotaMotion.valueChange
    }

    private var isInactive: Bool {
        bucket.isDisabled || bucket.clampedFraction == nil
    }

    /// From the displayed percent, not the raw fraction: a bar must never show a dot next to "0%".
    private var barFraction: Double {
        guard !bucket.isDisabled, let percent = settings.displayedPercent(for: bucket) else { return 0 }
        return Double(percent) / Self.fullPercent
    }

    /// Red at the limit: only visible in used mode, where an exhausted bar is full rather than empty.
    private var barTint: Color {
        switch bucket.level {
        case .exhausted: Theme.barExhausted
        case .low: Theme.barLow
        case .normal, nil: Theme.accent
        }
    }

    /// A disabled limit explains itself with the CLI's own wording (e.g. paused while the weekly limit is hit).
    private var caption: String? {
        if bucket.isDisabled {
            return bucket.detail.isEmpty ? nil : bucket.detail
        }
        let prefix = bucket.level == .exhausted ? String(localized: "Limit reached") : nil
        let reset = bucket.resetTime.map { ResetFormatting.caption(for: $0, now: now) }
        let parts = [prefix, reset].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private var accessibilityText: String {
        var parts = [groupName, bucket.spokenWindow]
        if bucket.isDisabled {
            parts.append(String(localized: "not active", comment: "VoiceOver, quota limit state"))
            if !bucket.detail.isEmpty { parts.append(bucket.detail) }
            return parts.joined(separator: ", ")
        }
        guard let displayed = settings.displayedPercent(for: bucket) else {
            parts.append(String(localized: "no data", comment: "VoiceOver, quota limit state"))
            return parts.joined(separator: ", ")
        }
        if bucket.level == .exhausted {
            parts.append(String(localized: "limit reached", comment: "VoiceOver, quota limit state"))
        } else if settings.showsUsedPercent {
            parts.append(String(localized: "\(displayed) percent used", comment: "VoiceOver"))
        } else {
            parts.append(String(localized: "\(displayed) percent left", comment: "VoiceOver"))
        }
        if let resetTime = bucket.resetTime {
            parts.append(ResetFormatting.spoken(for: resetTime, now: now))
        }
        if let elapsed = bucket.elapsedFraction(at: now) {
            let percent = Int((elapsed * Self.fullPercent).rounded())
            parts.append(String(localized: "\(percent) percent of the window elapsed", comment: "VoiceOver, time elapsed in the quota window"))
        }
        return parts.joined(separator: ", ")
    }
}

private struct CreditsRow: View {
    let credits: Credits

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            // Combined apart from the link, which must stay its own VoiceOver element to be reachable.
            HStack(alignment: .firstTextBaseline) {
                Text("AI credits")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(credits.remaining.formatted(.number.precision(.fractionLength(0...2)).locale(AppLocale.current)))
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            if credits.remaining == 0, let upgradeURL = credits.upgradeURL {
                Link("Upgrade", destination: upgradeURL)
                    // The system link color: the accent is too light for small text on the light material.
                    .tint(Color(nsColor: .linkColor))
            }
        }
        .font(.callout)
    }
}

/// Full-panel error used when there is no data to show yet.
private struct ErrorState: View {
    let message: String
    /// Retry is disabled during a refresh, like the header button, so a click does not queue another full CLI pass.
    let isRefreshing: Bool
    let retry: () -> Void

    private static let spacing: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            WarningLabel(message)
                .font(.callout)
                .textSelection(.enabled)
            Button("Retry", action: retry)
                .disabled(isRefreshing)
        }
    }
}

/// Compact error shown above stale data so the last known quota stays visible.
private struct ErrorBanner: View {
    let message: String
    /// Retry is disabled during a refresh, like the header button, so a click does not queue another full CLI pass.
    let isRefreshing: Bool
    let retry: () -> Void

    private static let maxLines = 3

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            WarningLabel(message)
                .font(.callout)
                .lineLimit(Self.maxLines)
                .textSelection(.enabled)
                .help(message)
            Spacer(minLength: 0)
            Button("Retry", action: retry)
                .disabled(isRefreshing)
                .controlSize(.small)
        }
    }
}

/// A full-width row styled like a menu item, with its keyboard shortcut shown on the trailing side.
private struct MenuRow: View {
    let title: LocalizedStringKey
    var shortcut: String?
    let action: () -> Void

    init(_ title: LocalizedStringKey, shortcut: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.shortcut = shortcut
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .foregroundStyle(.secondary)
                        // The shortcut is exposed by `.keyboardShortcut`; reading the glyphs would repeat it.
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(MenuRowStyle())
    }
}

/// Menu item look: no chrome, a rounded highlight under the pointer, on keyboard focus and while pressed.
private struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MenuRowBody(configuration: configuration)
    }
}

private struct MenuRowBody: View {
    let configuration: ButtonStyleConfiguration

    @State private var isHovered = false
    @Environment(\.isFocused) private var isFocused
    @Environment(\.isEnabled) private var isEnabled

    /// Meets the 24 pt minimum target.
    private static let minHeight: CGFloat = 24
    private static let horizontalPadding: CGFloat = 9
    private static let cornerRadius: CGFloat = 6
    private static let highlightOpacity = 0.1
    private static let pressedOpacity = 0.16

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        configuration.label
            .foregroundStyle(isEnabled ? .primary : .tertiary)
            .padding(.horizontal, Self.horizontalPadding)
            .frame(maxWidth: .infinity, minHeight: Self.minHeight, alignment: .leading)
            .contentShape(shape)
            // Instant, like system menus: a highlight that fades would lag behind the pointer.
            .background(shape.fill(Color.primary.opacity(highlightOpacity)))
            .onHover { isHovered = $0 }
    }

    private var highlightOpacity: Double {
        guard isEnabled else { return 0 }
        if configuration.isPressed { return Self.pressedOpacity }
        return isHovered || isFocused ? Self.highlightOpacity : 0
    }
}

/// Drawn by hand: the native linear Gauge keeps a knob at 0, which reads as "a little left" on an
/// exhausted or inactive limit. Here an empty limit is an empty track.
private struct QuotaBar: View {
    let fraction: Double
    let tint: Color
    /// Share of the window's time already elapsed, drawn as a vertical marker from left to right; nil hides it.
    let elapsedFraction: Double?

    private static let height: CGFloat = 6
    private static let markerWidth: CGFloat = 2
    /// Taller than the bar, so the marker still reads where it sits on the fill of the same weight.
    private static let markerHeight: CGFloat = 12
    /// A transparent gap on each side of the marker, so it stands apart from the fill and the track.
    private static let markerGap: CGFloat = 1

    var body: some View {
        Capsule()
            .fill(.quaternary)
            .overlay {
                GeometryReader { proxy in
                    Capsule()
                        .fill(tint)
                        .frame(width: fillWidth(in: proxy.size.width))
                    if let elapsedFraction {
                        let center = CGPoint(x: markerX(elapsedFraction, in: proxy.size.width), y: proxy.size.height / 2)
                        Capsule()
                            .frame(width: Self.markerWidth + 2 * Self.markerGap, height: Self.markerHeight)
                            .position(center)
                            .blendMode(.destinationOut)
                        Capsule()
                            .fill(.primary)
                            .frame(width: Self.markerWidth, height: Self.markerHeight)
                            .position(center)
                    }
                }
            }
            .frame(height: Self.height)
            // Limits the marker's gap to the bar instead of cutting through the panel's material.
            .compositingGroup()
            // The row is a single VoiceOver element that already reads the percent and the elapsed time.
            .accessibilityHidden(true)
    }

    /// Kept inside the bar's ends, so the marker never hangs off the track at the start or end of a window.
    private func markerX(_ fraction: Double, in width: CGFloat) -> CGFloat {
        let halfWidth = Self.markerWidth / 2
        return min(max(width * fraction, halfWidth), width - halfWidth)
    }

    /// A non-zero share never draws narrower than a round dot, so a tiny remainder stays visible.
    private func fillWidth(in width: CGFloat) -> CGFloat {
        guard fraction > 0 else { return 0 }
        return max(width * fraction, Self.height)
    }
}
