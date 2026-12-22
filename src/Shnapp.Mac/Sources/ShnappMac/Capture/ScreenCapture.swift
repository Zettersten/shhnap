@preconcurrency import ScreenCaptureKit
import AppKit
import CoreGraphics

enum CaptureError: LocalizedError {
    case permissionDenied
    case noDisplay

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "Allow Shnapp to record the screen in System Settings → Privacy & Security → Screen & System Audio Recording, then try again."
        case .noDisplay:
            "No display is available to capture."
        }
    }
}

struct PickableWindow {
    let id: CGWindowID
    /// Global display coordinates, top-left origin.
    let frame: CGRect
}

enum ScreenCapture {
    static var hasPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestPermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }

    static func captureScreen(_ screen: NSScreen) async throws -> CGImage {
        guard let id = displayID(of: screen) else { throw CaptureError.noDisplay }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else {
            throw CaptureError.noDisplay
        }
        let configuration = SCStreamConfiguration()
        configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
        configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
        configuration.showsCursor = false
        let filter = SCContentFilter(display: display, excludingWindows: [])
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// On-screen windows, front to back. Frames are in global display coordinates (top-left origin).
    static func onScreenWindows() -> [PickableWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let entries = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let excludedOwners: Set<String> = ["Window Server", "Dock", "Shnapp", "Control Center", "Notification Center"]
        return entries.compactMap { entry -> PickableWindow? in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let owner = entry[kCGWindowOwnerName as String] as? String,
                  !excludedOwners.contains(owner),
                  let number = entry[kCGWindowNumber as String] as? Int,
                  let bounds = entry[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= 40, frame.height >= 40 else { return nil }
            return PickableWindow(id: CGWindowID(number), frame: frame)
        }
    }
}
