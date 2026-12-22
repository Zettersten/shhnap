import AppKit
import Observation
import SwiftUI

/// Which settings pane is showing. Shared so the app menu's About item can open the About pane directly.
@MainActor
@Observable
final class SettingsNavigation {
    static let shared = SettingsNavigation()

    var pane: SettingsPane = .general
}

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    static let contentSize = NSSize(width: 720, height: 540)

    private var window: NSWindow?

    func show(_ pane: SettingsPane? = nil) {
        SettingsModel.shared.startLoading()
        if let pane {
            SettingsNavigation.shared.pane = pane
        }
        let window = window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func makeWindow() -> NSWindow {
        let view = SettingsView(model: SettingsModel.shared, navigation: SettingsNavigation.shared)
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = "Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 640, height: 480)
        window.setContentSize(Self.contentSize)
        window.center()
        return window
    }
}

/// Replaces the default About and Settings items. About opens the About & Updates pane, so both paths show the same content.
struct SettingsCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Shnapp") {
                SettingsWindowController.shared.show(.about)
            }
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                SettingsWindowController.shared.show()
            }
            .keyboardShortcut(",", modifiers: .command)
        }
    }
}
