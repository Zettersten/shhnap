import AppKit
@preconcurrency import ScreenCaptureKit

/// Developer hook: writes each visible window of this app to PNG for visual review (SHNAPP_SNAPSHOT_TO).
@MainActor
enum SnapshotHook {
    static func captureWindows(into directory: URL) async {
        for (index, window) in NSApp.windows.enumerated() where window.isVisible {
            let url = directory.appending(path: "window-\(index).png")
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let target = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
                    throw CaptureError.noDisplay
                }
                let configuration = SCStreamConfiguration()
                configuration.width = Int(target.frame.width * 2)
                configuration.height = Int(target.frame.height * 2)
                configuration.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration)
                if let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    try data.write(to: url)
                }
                print("captured \(url.lastPathComponent) via ScreenCaptureKit")
            } catch {
                print("ScreenCaptureKit failed for window \(index): \(error.localizedDescription)")
                guard let view = window.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: url)
                }
            }
        }
    }
}
