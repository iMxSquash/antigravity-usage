import ServiceManagement

/// Thin wrapper over the login item API. State lives in the system, not in UserDefaults,
/// because the user can also change it in System Settings > General > Login Items.
enum LaunchAtLogin {
    /// Registered, even if macOS still waits for the user's approval: the user did turn it on.
    static var isRegistered: Bool {
        [.enabled, .requiresApproval].contains(SMAppService.mainApp.status)
    }

    /// macOS may ask the user to approve the login item in System Settings first.
    static var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
