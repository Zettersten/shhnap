import AppKit
import Foundation
import Observation
import os
import SwiftUI

/// The latest settings, readable from any thread without a bridge call. The first read loads settings.json.
enum SettingsStore {
    private static let latest = OSAllocatedUnfairLock<ShnappSettings?>(initialState: nil)

    static var current: ShnappSettings {
        latest.withLock { (state: inout ShnappSettings?) -> ShnappSettings in
            if let cached = state {
                return cached
            }
            let loaded = (try? CoreBridge.loadSettings(root: LibraryLocation.defaultRoot)) ?? ShnappSettings()
            state = loaded
            return loaded
        }
    }

    static func publish(_ settings: ShnappSettings) {
        latest.withLock { $0 = settings }
    }
}

/// Mirrors Core's ValidateSettings so the interface never saves a value Core would reject.
enum SettingsValidation {
    static let frameRates = [0, 30, 60, 120]
    static let maximumDeviceIDLength = 512

    static func problem(in settings: ShnappSettings) -> String? {
        if let frameRate = settings.videoFrameRate, !frameRates.contains(frameRate) {
            return "Legacy video frame rate is invalid."
        }
        if !isValidDeviceID(settings.videoMicrophoneSourceId) {
            return "Microphone device identifier is invalid."
        }
        if !isValidDeviceID(settings.cameraSourceId) {
            return "Camera device identifier is invalid."
        }
        return nil
    }

    static func isValidDeviceID(_ identifier: String?) -> Bool {
        guard let identifier else { return true }
        return identifier.utf16.count <= maximumDeviceIDLength && !identifier.contains("\0")
    }
}

/// Core's argument errors end with the parameter name; the message itself is what the user should read.
func userMessage(for error: Error) -> String {
    let message = error.localizedDescription
    guard message.hasSuffix("')"), let range = message.range(of: " (Parameter '", options: .backwards) else {
        return message
    }
    return String(message[..<range.lowerBound])
}

enum ThemeAppearance {
    @MainActor
    static func apply(_ theme: ShnappTheme) {
        switch theme {
        case .system: NSApplication.shared.appearance = nil
        case .light: NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case .dark: NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// The only writer of settings.json. Other features read the latest values through SettingsStore.current.
@MainActor
@Observable
final class SettingsModel {
    static let shared = SettingsModel(root: LibraryLocation.defaultRoot)

    let root: URL
    private(set) var settings = ShnappSettings()
    private(set) var cameras: [DeviceChoice] = []
    private(set) var microphones: [DeviceChoice] = []
    private(set) var errorMessage: String?
    private(set) var loginItemNotice: String?

    private var lastSaved = ShnappSettings()
    private var saveQueue: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var hasLoaded = false

    init(root: URL) {
        self.root = root
    }

    /// Call once at launch so the saved theme applies before any window is shown. Safe to call again.
    func startLoading() {
        guard loadTask == nil else { return }
        loadTask = Task { await load() }
    }

    func load() async {
        let root = root
        do {
            let loaded = try await Task.detached { try CoreBridge.loadSettings(root: root) }.value
            lastSaved = loaded
            commit(loaded)
            errorMessage = nil
        } catch {
            errorMessage = userMessage(for: error)
        }
        hasLoaded = true
    }

    func refreshDevices() {
        cameras = DeviceChoices.cameras()
        microphones = DeviceChoices.microphones()
    }

    var missingCameraID: String? {
        missingDeviceID(settings.cameraSourceId, in: cameras)
    }

    var missingMicrophoneID: String? {
        missingDeviceID(settings.videoMicrophoneSourceId, in: microphones)
    }

    /// Applies one change. A refused value leaves the settings untouched; an accepted one shows at once and saves in order.
    func update(_ change: (inout ShnappSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        guard hasLoaded else {
            errorMessage = "Settings are still loading. Try again in a moment."
            return
        }
        if let problem = SettingsValidation.problem(in: next) {
            errorMessage = problem
            return
        }
        errorMessage = nil
        commit(next)
        save(next)
    }

    /// Registers or unregisters the login item first; the saved setting changes only when macOS accepts it.
    func setStartOnLogin(_ enabled: Bool) {
        guard hasLoaded else {
            errorMessage = "Settings are still loading. Try again in a moment."
            return
        }
        do {
            try LoginItem.setEnabled(enabled)
        } catch {
            errorMessage = "Shnapp could not change its sign-in item. \(error.localizedDescription)"
            return
        }
        loginItemNotice = enabled && LoginItem.needsApproval ? LoginItem.approvalNotice : nil
        update { $0.startOnLogin = enabled }
    }

    func binding<Value>(_ keyPath: WritableKeyPath<ShnappSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { value in self.update { $0[keyPath: keyPath] = value } })
    }

    /// Maps the empty string to nil, which Core reads as "use the default device".
    func deviceBinding(_ keyPath: WritableKeyPath<ShnappSettings, String?>) -> Binding<String> {
        Binding(
            get: { self.settings[keyPath: keyPath] ?? "" },
            set: { identifier in self.update { $0[keyPath: keyPath] = identifier.isEmpty ? nil : identifier } })
    }

    private func missingDeviceID(_ identifier: String?, in choices: [DeviceChoice]) -> String? {
        guard let identifier, !identifier.isEmpty, !choices.contains(where: { $0.id == identifier }) else {
            return nil
        }
        return identifier
    }

    private func commit(_ value: ShnappSettings) {
        settings = value
        SettingsStore.publish(value)
        ThemeAppearance.apply(value.theme)
        CameraSettings.selectedDeviceID = value.cameraSourceId ?? ""
    }

    /// Waits for queued settings writes, for quit.
    func waitForSaves() async {
        await saveQueue?.value
    }

    private func save(_ value: ShnappSettings) {
        let root = root
        let previous = saveQueue
        saveQueue = Task {
            await previous?.value
            do {
                try await Task.detached { try CoreBridge.saveSettings(root: root, settings: value) }.value
                lastSaved = value
            } catch {
                if settings == value {
                    commit(lastSaved)
                }
                errorMessage = userMessage(for: error)
            }
        }
    }
}
