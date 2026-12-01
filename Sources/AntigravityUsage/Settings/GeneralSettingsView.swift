import AppKit
import QuotaKit
import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var settings: AppSettings
    let store: QuotaStore

    @State private var launchesAtLogin = LaunchAtLogin.isRegistered
    @State private var loginNeedsApproval = LaunchAtLogin.needsApproval
    @State private var loginError: String?
    @State private var detectedCLIPath: String?
    @State private var pendingRefresh: Task<Void, Never>?
    @State private var relaunchError: String?

    private static let secondsPerMinute = 60.0
    /// Typing a path should not launch the CLI on every keystroke.
    private static let overrideRefreshDelay: Duration = .milliseconds(800)

    var body: some View {
        Form {
            Section {
                Picker("Language", selection: $settings.languageCode) {
                    Text("System (\(AppLanguage.nativeName(AppLanguage.systemDefault)))").tag(String?.none)
                    ForEach(AppLanguage.available, id: \.self) { code in
                        Text(verbatim: AppLanguage.nativeName(code)).tag(Optional(code))
                    }
                }
                if AppLanguage.needsRestart(for: settings.languageCode) {
                    LabeledContent {
                        if AppLanguage.canRelaunch {
                            Button("Restart Now") {
                                AppLanguage.relaunch { relaunchError = $0 }
                            }
                        }
                    } label: {
                        Text("The new language applies after the app restarts.")
                    }
                    if let relaunchError {
                        WarningLabel(String(localized: "Could not restart the app: \(relaunchError)", comment: "A system error message"))
                    }
                }
            }
            // The restart row appears below the picker; VoiceOver users would not otherwise learn about it.
            .onChange(of: settings.languageCode) {
                relaunchError = nil
                guard AppLanguage.needsRestart(for: settings.languageCode) else { return }
                AccessibilityNotification.Announcement(String(localized: "The new language applies after the app restarts.")).post()
            }

            Section {
                Picker("Refresh every", selection: refreshMinutes) {
                    ForEach(AppSettings.refreshOptionsInMinutes, id: \.self) { minutes in
                        Text("\(minutes) minutes").tag(minutes)
                    }
                }
                Toggle("Launch at login", isOn: launchAtLoginBinding)
                if let loginError {
                    WarningLabel(loginError)
                }
                if loginNeedsApproval {
                    LabeledContent {
                        Button("Open Login Items") { LaunchAtLogin.openSystemSettings() }
                    } label: {
                        WarningLabel(String(localized: "macOS needs your approval in System Settings before the app can open at login."))
                    }
                }
            } footer: {
                Text("Each refresh runs the CLI twice, about 2 s each (more when a session auto-start runs). Launch at login works best when the app is in the Applications folder.")
            }

            AutoStartSettingsSection(settings: settings, store: store)

            Section {
                LabeledContent("Detected") {
                    if let detectedCLIPath {
                        Text(detectedCLIPath)
                            .monospaced()
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .help(detectedCLIPath)
                    } else {
                        Text("Not found")
                            .foregroundStyle(.primary)
                    }
                }
                TextField("Custom path", text: $settings.cliPathOverride, prompt: Text("Auto-detect"))
                HStack {
                    Spacer()
                    Button("Use auto-detect") { settings.cliPathOverride = "" }
                        .disabled(settings.cliPathOverride.isEmpty)
                    Button("Choose\u{2026}", action: chooseCLI)
                }
            } header: {
                Text("Antigravity CLI")
            } footer: {
                Text("The app reads your quota from this tool. When a custom path is set, only that path is used.")
            }
        }
        .settingsForm()
        .task { detectedCLIPath = Self.detectCLIPath() }
        .onChange(of: settings.cliPathOverride) { scheduleRefresh() }
        // The login item can also be changed in System Settings while this window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            syncLoginState()
        }
    }

    /// AppSettings snaps the stored interval to an option, so the displayed value is the one in use.
    private var refreshMinutes: Binding<Int> {
        Binding {
            Int(settings.refreshInterval / Self.secondsPerMinute)
        } set: { minutes in
            settings.refreshInterval = Double(minutes) * Self.secondsPerMinute
        }
    }

    /// Bound by hand so a failed change can be reverted without re-triggering another system call.
    private var launchAtLoginBinding: Binding<Bool> {
        Binding {
            launchesAtLogin
        } set: { enabled in
            do {
                try LaunchAtLogin.setEnabled(enabled)
                loginError = nil
            } catch {
                loginError = String(localized: "Could not change the login item: \(error.localizedDescription)", comment: "A system error message")
            }
            syncLoginState()
        }
    }

    private func syncLoginState() {
        launchesAtLogin = LaunchAtLogin.isRegistered
        loginNeedsApproval = LaunchAtLogin.needsApproval
    }

    private func chooseCLI() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        // The usual install locations (~/.local, ~/.t3) are hidden folders.
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        panel.message = String(localized: "Choose the antigravity executable", comment: "Open panel message; antigravity is the CLI's file name")
        panel.prompt = String(localized: "Choose", comment: "Open panel button")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Stored as ~/... so the home folder name never shows in Settings; CLILocator expands it.
        settings.cliPathOverride = (url.path as NSString).abbreviatingWithTildeInPath
    }

    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        pendingRefresh = Task {
            try? await Task.sleep(for: Self.overrideRefreshDelay)
            guard !Task.isCancelled else { return }
            await store.refresh()
        }
    }

    private static func detectCLIPath() -> String? {
        let locator = CLILocator(overridePath: nil, homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
        // Shown as ~/...: the home folder name is personal and adds nothing here.
        return (try? locator.locate().path).map { ($0 as NSString).abbreviatingWithTildeInPath }
    }
}
