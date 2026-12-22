import AVFoundation
import Foundation

/// A video camera Shnapp can use. `id` is AVFoundation's persistent unique ID.
struct CameraDevice: Identifiable, Hashable {
    let id: String
    let localizedName: String
    let isDefault: Bool
}

/// The camera chosen in Settings. An empty ID means Automatic: the system default camera.
enum CameraSettings {
    static let deviceIDKey = "cameraDeviceID"

    static var selectedDeviceID: String {
        get { UserDefaults.standard.string(forKey: deviceIDKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: deviceIDKey) }
    }
}

enum CameraDiscovery {
    static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified).devices
    }

    static func defaultDevice() -> AVCaptureDevice? {
        AVCaptureDevice.default(for: .video)
    }

    /// Returns the saved camera when it is connected; otherwise the system default, so Automatic and a missing camera both fall back.
    static func device(preferredID: String) -> AVCaptureDevice? {
        if !preferredID.isEmpty, let match = devices().first(where: { $0.uniqueID == preferredID }) {
            return match
        }
        return defaultDevice() ?? devices().first
    }
}

enum CameraError: LocalizedError, Equatable {
    case noCamera
    case accessDenied
    case busy
    case notRunning
    case unavailable
    case captureFailed
    case stopped
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noCamera:
            "No camera is connected. Connect a camera and try again."
        case .accessDenied:
            "Allow Shnapp to use the camera in System Settings → Privacy & Security → Camera, then try again."
        case .busy:
            "The camera is already in use by Shnapp. Finish or cancel the current photo first."
        case .notRunning:
            "The camera is not running. Try again."
        case .unavailable:
            "This camera could not be opened. Close other apps using it, or choose another camera in Settings."
        case .captureFailed:
            "The camera could not take a photo. Check its connection and try again."
        case .stopped:
            "The camera stopped working or was disconnected. Choose another camera or try again."
        case .cancelled:
            "The photo was cancelled."
        }
    }
}
