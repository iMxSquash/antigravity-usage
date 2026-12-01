import SwiftUI

/// Settings window with toolbar tabs, like the Settings of Safari or Mail.
struct SettingsView: View {
    let settings: AppSettings
    let store: QuotaStore

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettingsView(settings: settings, store: store)
            }
            Tab("Menu Bar", systemImage: "menubar.rectangle") {
                MenuBarSettingsView(settings: settings, store: store)
            }
            Tab("Notifications", systemImage: "bell.badge") {
                NotificationSettingsView(settings: settings, store: store)
            }
        }
        // No app-wide tint: switches and pickers keep the accent color the user chose in System Settings.
    }
}

private enum SettingsMetrics {
    static let width: CGFloat = 520
}

extension View {
    /// A grouped form at the Settings width, as tall as its content: the window then fits each tab
    /// without empty space, and switches height when the tab changes, like system Settings windows.
    func settingsForm() -> some View {
        formStyle(.grouped)
            .toggleStyle(.switch)
            .scrollDisabled(true)
            .frame(width: SettingsMetrics.width)
            .fixedSize(horizontal: false, vertical: true)
    }
}
