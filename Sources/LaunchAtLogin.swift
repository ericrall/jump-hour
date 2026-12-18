import Foundation
import ServiceManagement

/// Login-item state, read from the system rather than mirrored in UserDefaults —
/// a copy in prefs would drift the moment the user removes the item in System
/// Settings.
enum LaunchAtLogin {
    enum State {
        case enabled
        case disabled
        case requiresApproval
        case unavailable(String)
    }

    static var state: State {
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered, .notFound:
            return .disabled
        @unknown default:
            return .disabled
        }
    }

    static var isEnabled: Bool {
        if case .enabled = state { return true }
        return false
    }

    /// Returns nil on success, a user-facing message on failure.
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
