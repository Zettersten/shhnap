import CShnappCore
import Foundation

/// Mirrors Core's theme strings.
enum ShnappTheme: String, Codable, CaseIterable, Sendable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"
}

/// The capture modes Core accepts for the Print Screen key.
enum PrintScreenMode: String, Codable, CaseIterable, Sendable {
    case window = "Window"
    case fullScreen = "FullScreen"
    case region = "Region"
}

/// User preferences, mirroring Core's ShnappSettings. Core writes every key except the ones marked optional.
struct ShnappSettings: Codable, Equatable, Sendable {
    var startOnLogin: Bool = false
    var theme: ShnappTheme = .system
    var autoCopy: Bool = false
    var windowShadow: Bool = true
    var printScreenEnabled: Bool = false
    var printScreenMode: PrintScreenMode = .fullScreen
    var videoCaptureSystemAudio: Bool = false
    var videoCaptureMicrophone: Bool = false
    /// Legacy frame rate, read from older builds. Core omits it when zero, so nil is omitted here.
    var videoFrameRate: Int? = nil
    var videoCaptureCursor: Bool = true
    /// Microphone device identifier; nil uses the system default.
    var videoMicrophoneSourceId: String? = nil
    var videoCaptureCamera: Bool = false
    /// Camera device identifier; nil chooses an available camera.
    var cameraSourceId: String? = nil
}

extension CoreBridge {
    /// Loads `<root>/settings.json`, or Core's defaults when the file is absent.
    static func loadSettings(root: URL) throws -> ShnappSettings {
        let response = root.path(percentEncoded: false).withCString { shnapp_load_settings($0) }
        return try decode(ShnappSettings.self, response)
    }

    /// Validates with Core and atomically replaces `<root>/settings.json`.
    static func saveSettings(root: URL, settings: ShnappSettings) throws {
        let json = try encode(settings)
        let response = root.path(percentEncoded: false).withCString { rootPath in
            json.withCString { shnapp_save_settings(rootPath, $0) }
        }
        _ = try decode(Bool?.self, response)
    }
}
