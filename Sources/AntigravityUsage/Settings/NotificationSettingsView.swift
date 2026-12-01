import AppKit
import SwiftUI

struct NotificationSettingsView: View {
    @Bindable var settings: AppSettings
    let store: QuotaStore

    @State private var isBlocked = false

    private static let notificationSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
    )

    var body: some View {
        Form {
            Section {
                Toggle("Enable notifications", isOn: notificationsBinding)
                if isBlocked {
                    LabeledContent {
                        if let url = Self.notificationSettingsURL {
                            Button("Open Notification Settings") { NSWorkspace.shared.open(url) }
                        }
                    } label: {
                        WarningLabel(String(localized: "Notifications are blocked for Antigravity Usage."))
                    }
                }
            } footer: {
                Text("Off by default. macOS asks for permission first.")
            }

            Section {
                ForEach(AppSettings.availableThresholds, id: \.self) { threshold in
                    Toggle(Self.label(for: threshold), isOn: thresholdBinding(threshold))
                }
                Toggle("When a limit resets", isOn: $settings.notifyOnReset)
            } header: {
                Text("Alerts")
            } footer: {
                Text("When remaining quota reaches a level, or a limit resets.")
            }
            .disabled(!settings.notificationsEnabled)
        }
        .settingsForm()
        // Permission can change in System Settings at any time: check when the tab shows and when the user comes back.
        .task { await syncBlockedState() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await syncBlockedState() }
        }
    }

    /// Also runs while blocked with the switch off: the user may have just allowed notifications in
    /// System Settings through the button under the warning.
    private func syncBlockedState() async {
        guard settings.notificationsEnabled || isBlocked else { return }
        isBlocked = await store.areNotificationsDenied()
    }

    /// Turning on asks for permission first and falls back to off when the user or the system refuses.
    private var notificationsBinding: Binding<Bool> {
        Binding {
            settings.notificationsEnabled
        } set: { enabled in
            settings.notificationsEnabled = enabled
            guard enabled else {
                isBlocked = false
                return
            }
            Task {
                let granted = await store.requestNotificationPermission()
                // The user may have switched the toggle off while the system prompt was open.
                guard settings.notificationsEnabled else { return }
                settings.notificationsEnabled = granted
                isBlocked = !granted
            }
        }
    }

    private func thresholdBinding(_ threshold: Int) -> Binding<Bool> {
        Binding {
            settings.alertThresholds.contains(threshold)
        } set: { isOn in
            if isOn {
                settings.alertThresholds.insert(threshold)
            } else {
                settings.alertThresholds.remove(threshold)
            }
        }
    }

    private static func label(for threshold: Int) -> String {
        threshold == 0
            ? String(localized: "Limit reached")
            : String(localized: "\(threshold)% left", comment: "Alert threshold, in remaining percent")
    }
}
