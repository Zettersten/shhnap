import AVFoundation
import Foundation
import ServiceManagement

/// Start on login through the app's main login item. macOS owns this state; settings.json only records the user's choice.
enum LoginItem {
    static let approvalNotice = "macOS needs your approval before Shnapp starts at sign-in. Turn it on under Login Items in System Settings."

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
