import Foundation
import ServiceManagement

/// macOS "Open at Login" option (Everything's "Everything on startup" analogue).
///
/// Uses `SMAppService.mainApp` (macOS 13+), the modern replacement for login
/// items: no helper bundle or AppleScript needed. Registration is tied to the
/// app bundle path, so the app should stay at a stable location (e.g.
/// /Applications/Mine.app) for the login item to survive moves.
enum LaunchAtLogin {
    /// Current registration state as reported by the system.
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Register or unregister the app as a login item. Throws on failure
    /// (e.g. user denied in System Settings, or unsigned/odd bundle location).
    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
        } else {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
        }
    }
}