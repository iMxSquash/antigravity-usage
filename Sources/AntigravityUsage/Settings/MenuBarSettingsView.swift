import SwiftUI

struct MenuBarSettingsView: View {
    @Bindable var settings: AppSettings
    let store: QuotaStore

    private static let tileSpacing: CGFloat = 20

    var body: some View {
        Form {
            Section {
                HStack(spacing: Self.tileSpacing) {
                    ForEach(MenuBarStyle.allCases) { style in
                        MenuBarStyleTile(
                            style: style,
                            isSelected: settings.menuBarStyle == style,
                            preview: MenuBarLabel(store: store, settings: settings, style: style)
                        ) {
                            settings.menuBarStyle = style
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Style")
            } header: {
                Text("Menu bar icon")
            }

            Section {
                Picker("Group", selection: $settings.menuBarGroup) {
                    Text("All groups").tag(String?.none)
                    ForEach(groupNames, id: \.self) { name in
                        Text(name).tag(Optional(name))
                    }
                }
                Picker("Limit", selection: $settings.menuBarWindow) {
                    ForEach(MenuBarWindow.allCases) { window in
                        Text(window.title).tag(window)
                    }
                }
                Toggle("Show used instead of remaining", isOn: $settings.showsUsedPercent)
                Toggle("Show elapsed time on the ring", isOn: $settings.showsTimeMarkerInMenuBar)
            } footer: {
                Text("The menu bar follows the chosen limit only, even while it is paused, or the one with the least quota left with Most constrained. The tick on the ring shows how much of that limit's window has elapsed.")
            }

            Section {
                Toggle("Status colors", isOn: $settings.usesStatusColors)
            } footer: {
                Text("Blue, amber at \(QuotaLevel.lowThresholdPercent)% or less left, red at the limit. When off, the icon adapts to the menu bar like system icons.")
            }
        }
        .settingsForm()
    }

    /// Group names from the latest report, plus the saved choice if it is missing, so the selection stays valid.
    private var groupNames: [String] {
        var names = store.report?.groups.map(\.name) ?? []
        if let saved = settings.menuBarGroup, !names.contains(saved) {
            names.append(saved)
        }
        return names
    }
}

/// A selectable style, like the Appearance tiles in System Settings: a live preview of the menu bar
/// item above its name, ringed in the accent color when selected.
private struct MenuBarStyleTile: View {
    let style: MenuBarStyle
    let isSelected: Bool
    let preview: MenuBarLabel
    let select: () -> Void

    private static let previewSize = CGSize(width: 96, height: 60)
    private static let previewCornerRadius: CGFloat = 8
    private static let ringWidth: CGFloat = 3
    private static let ringGap: CGFloat = 2
    /// Concentric with the preview: the ring's radius grows by the distance between the two edges.
    private static let ringInset = ringWidth + ringGap
    private static let ringCornerRadius = previewCornerRadius + ringInset
    private static let captionSpacing: CGFloat = 4

    @Environment(\.pixelLength) private var pixelLength

    var body: some View {
        let previewShape = RoundedRectangle(cornerRadius: Self.previewCornerRadius, style: .continuous)
        let ringShape = RoundedRectangle(cornerRadius: Self.ringCornerRadius, style: .continuous)
        Button(action: select) {
            VStack(spacing: Self.captionSpacing) {
                preview
                    .font(.body)
                    .frame(width: Self.previewSize.width, height: Self.previewSize.height)
                    .background(.fill.tertiary, in: previewShape)
                    .overlay(previewShape.strokeBorder(.separator, lineWidth: pixelLength))
                    .padding(Self.ringInset)
                    .overlay {
                        if isSelected {
                            ringShape.strokeBorder(Theme.accent, lineWidth: Self.ringWidth)
                        }
                    }
                // Selection is also told by the ring's shape and a heavier caption, not by color alone.
                Text(style.title)
                    .font(.subheadline)
                    .fontWeight(isSelected ? .semibold : .regular)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(.focusEffect, ringShape)
        .accessibilityLabel(style.spokenTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private extension MenuBarStyle {
    var title: String {
        switch self {
        case .iconAndPercent: String(localized: "Ring and %", comment: "Menu bar style: progress ring and percent")
        case .iconOnly: String(localized: "Ring", comment: "Menu bar style: progress ring only")
        // A symbol, the same in every language.
        case .percentOnly: "%"
        }
    }

    /// "%" alone is read as a bare symbol by VoiceOver.
    var spokenTitle: String {
        switch self {
        case .iconAndPercent: String(localized: "Ring and percent", comment: "VoiceOver, menu bar style")
        case .iconOnly: String(localized: "Ring only", comment: "VoiceOver, menu bar style")
        case .percentOnly: String(localized: "Percent only", comment: "VoiceOver, menu bar style")
        }
    }
}

private extension MenuBarWindow {
    var title: String {
        switch self {
        case .mostConstrained: String(localized: "Most constrained", comment: "Menu bar limit: the window with the least quota left")
        case .fiveHour: String(localized: "Session (5 h)")
        case .weekly: String(localized: "Weekly", comment: "Weekly quota limit")
        }
    }
}
