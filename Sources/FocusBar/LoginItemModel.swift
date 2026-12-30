import Combine
import ServiceManagement

/// Reflects macOS's actual state, not a separate optimistic preference.
/// Reading status is passive; register/unregister only run after an explicit toggle.
@MainActor
final class LoginItemModel: ObservableObject {
    @Published private(set) var status = SMAppService.mainApp.status
    @Published private(set) var errorMessage: String?

    var enabled: Bool { status == .enabled }
    var needsApproval: Bool { status == .requiresApproval }
    var unavailable: Bool { status == .notFound }
    var statusDescription: String {
        switch status {
        case .enabled: return "FocusBar opens automatically when you log in."
        case .requiresApproval: return "Waiting for approval in System Settings. Automatic launch is not enabled yet."
        case .notRegistered: return "Off. FocusBar opens only when you launch it."
        case .notFound: return "macOS can’t find this app as a login item. Keep it in a stable location, such as Applications, and reopen it."
        @unknown default: return "macOS returned an unknown login-item status."
        }
    }

    func refresh() { status = SMAppService.mainApp.status }

    func setEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                if status != .enabled && status != .requiresApproval {
                    try SMAppService.mainApp.register()
                }
            } else if status == .enabled || status == .requiresApproval {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            errorMessage = "Launch at login could not be changed: \(error.localizedDescription)"
        }
        refresh()
    }

    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
