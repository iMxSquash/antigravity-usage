import SwiftUI

@main
struct AntigravityUsageApp: App {
    @State private var settings: AppSettings
    @State private var store: QuotaStore

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _store = State(initialValue: QuotaStore(settings: settings))
    }

    var body: some Scene {
        MenuBarExtra {
            QuotaPanelView(store: store, settings: settings)
        } label: {
            MenuBarLabel(store: store, settings: settings)
                // Restarting on interval changes applies a new interval right away, not after the old wait.
                .task(id: settings.refreshInterval) { await store.poll() }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(settings: settings, store: store)
        }
        // Each tab sets its own height, so the window fits the selected tab like system Settings windows.
        .windowResizability(.contentSize)
    }
}
