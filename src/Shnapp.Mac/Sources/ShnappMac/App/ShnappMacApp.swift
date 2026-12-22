import AppKit
import SwiftUI

@main
struct ShnappMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Shnapp", id: "library") {
            LibraryView(store: LibraryStore.shared)
        }
        .defaultSize(width: 1180, height: 780)
        .commands { SettingsCommands() }

        MenuBarExtra {
            MenuBarMenu()
        } label: {
            Image(nsImage: ShnappBrand.menuBarImage)
                .accessibilityLabel("Shnapp")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            await EditorWindowController.shared.flushAllPendingSaves()
            await VideoEditorWindowController.shared.waitForSaves()
            await SettingsModel.shared.waitForSaves()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            let environment = ProcessInfo.processInfo.environment
            if let export = environment["SHNAPP_EXPORT_FLATTENED"],
               let value = environment["SHNAPP_OPEN_DOCUMENT"], let id = UUID(uuidString: value) {
                Task {
                    await EditorWindowController.shared.exportFlattened(id: id, to: URL(fileURLWithPath: export))
                    NSApp.terminate(nil)
                }
                return
            }
            HotKeys.install()
            SettingsModel.shared.startLoading()
            RecordingCoordinator.shared.onFinish = { RecordingHandoff.receive($0) }
            if let value = environment["SHNAPP_OPEN_DOCUMENT"], let id = UUID(uuidString: value) {
                Task { await EditorWindowController.shared.open(id: id) }
            }
            if let appearance = environment["SHNAPP_APPEARANCE"] {
                NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
            }
            if let directory = environment["SHNAPP_SNAPSHOT_TO"] {
                let delay = Double(environment["SHNAPP_SNAPSHOT_DELAY"] ?? "") ?? 4
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(delay))
                    await SnapshotHook.captureWindows(into: URL(fileURLWithPath: directory, isDirectory: true))
                    NSApp.terminate(nil)
                }
            }
        }
    }
}

struct MenuBarMenu: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("New window shnapp") { CaptureCoordinator.shared.start(.window) }
            .keyboardShortcut("4", modifiers: [.control, .shift])
        Button("New full-screen shnapp") { CaptureCoordinator.shared.start(.display) }
            .keyboardShortcut("3", modifiers: [.control, .shift])
        Button("New region shnapp") { CaptureCoordinator.shared.start(.region) }
            .keyboardShortcut("2", modifiers: [.control, .shift])
        Button("New camera photo") { CameraCapture.shared.start() }
            .keyboardShortcut("5", modifiers: [.control, .shift])
        Divider()
        if RecordingCoordinator.shared.isRecording {
            Button("Stop Recording") { RecordingCoordinator.shared.stop() }
            Divider()
        }
        Button("Record window video") { RecordingCoordinator.shared.start(.window) }
            .keyboardShortcut("4", modifiers: [.option, .shift])
        Button("Record full-screen video") { RecordingCoordinator.shared.start(.display) }
            .keyboardShortcut("3", modifiers: [.option, .shift])
        Button("Record region video") { RecordingCoordinator.shared.start(.region) }
            .keyboardShortcut("2", modifiers: [.option, .shift])
        Divider()
        Button("Open Library") {
            openWindow(id: "library")
            NSApp.activate()
        }
        Button("Settings…") { SettingsWindowController.shared.show() }
            .keyboardShortcut(",", modifiers: .command)
        Divider()
        Button("Quit Shnapp") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
