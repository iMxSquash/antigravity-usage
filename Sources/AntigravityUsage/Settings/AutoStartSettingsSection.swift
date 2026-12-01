import QuotaKit
import SwiftUI

/// One switch per quota group to start its 5-hour session automatically, with the last outcome.
struct AutoStartSettingsSection: View {
    let settings: AppSettings
    let store: QuotaStore

    var body: some View {
        Section {
            if groupNames.isEmpty {
                Text("Available once the quota has loaded.")
            }
            ForEach(groupNames, id: \.self) { name in
                Toggle(isOn: binding(for: name)) {
                    Text(name)
                    if let status = settings.autoStartStatus[name] {
                        Text(status)
                    }
                }
                // The outcome sits in the row's subtitle; a VoiceOver user moving between
                // controls would not hear why auto-start turned itself off.
                .accessibilityHint(settings.autoStartStatus[name] ?? "")
            }
        } header: {
            Text("Session auto-start")
        } footer: {
            Text("When a group's 5-hour window is idle, send a one-word prompt with its cheapest model so the window starts counting while you are away. Each start uses a little quota. It is designed never to run once the weekly limit is reached, so it does not draw on AI credits.")
        }
    }

    /// Groups from the latest report, plus any enabled group the report no longer lists, so it can be turned off.
    private var groupNames: [String] {
        let reported = store.report?.groups.map(\.name) ?? []
        return reported + settings.autoStartGroups.subtracting(reported).sorted()
    }

    private func binding(for name: String) -> Binding<Bool> {
        Binding {
            settings.autoStartGroups.contains(name)
        } set: { isOn in
            if isOn {
                settings.autoStartGroups.insert(name)
                // A fresh opt-in gets a fresh chance, even if an earlier attempt set the cooldown.
                settings.autoStartLastAttempt[name] = nil
                settings.autoStartStatus[name] = nil
            } else {
                settings.autoStartGroups.remove(name)
            }
        }
    }
}
