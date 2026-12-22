import AVFoundation
import AppKit
import CoreGraphics

/// Takes photos from a connected camera. `start()` opens a floating preview for the hotkey. `grabImage` takes one still with no UI, for the editor.
@MainActor
final class CameraCapture {
    static let shared = CameraCapture()

    private var activeSession: CameraSession?
    private var panel: CameraPanel?
    private var isOpening = false

    private var isBusy: Bool { isOpening || activeSession != nil }

    func availableCameras() -> [CameraDevice] {
        let defaultID = CameraDiscovery.defaultDevice()?.uniqueID
        return CameraDiscovery.devices().map {
            CameraDevice(id: $0.uniqueID, localizedName: $0.localizedName, isDefault: $0.uniqueID == defaultID)
        }
    }

    /// Opens the preview panel. Take Photo saves the photo as a shnapp and opens it in the editor.
    func start() {
        guard !isBusy else { return }
        Task {
            do {
                try await startSession(deviceID: CameraSettings.selectedDeviceID)
                showPanel()
            } catch {
                report(error)
            }
        }
    }

    /// Takes one still with no panel. Errors are thrown so the caller can show them.
    func grabImage(deviceID: String = CameraSettings.selectedDeviceID) async throws -> CGImage {
        try await startSession(deviceID: deviceID)
        defer { stopSession() }
        try await Task.sleep(for: .milliseconds(500))
        return try await takePhoto()
    }

    /// Starts a preview and capture session on one camera. An empty ID means Automatic.
    func startSession(deviceID: String = CameraSettings.selectedDeviceID) async throws {
        guard !isBusy else { throw CameraError.busy }
        isOpening = true
        defer { isOpening = false }

        guard let device = CameraDiscovery.device(preferredID: deviceID) else { throw CameraError.noCamera }
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw CameraError.accessDenied }

        let session = try CameraSession(device: device)
        session.onFailure = { [weak self] error in self?.sessionFailed(error) }
        try await session.start()
        activeSession = session
    }

    func takePhoto() async throws -> CGImage {
        guard let session = activeSession else { throw CameraError.notRunning }
        return try await session.takePhoto()
    }

    func stopSession() {
        activeSession?.stop()
        activeSession = nil
    }

    private func showPanel() {
        guard let session = activeSession else { return }
        let panel = CameraPanel(previewSession: session.previewSession)
        panel.onTake = { [weak self] in self?.takeFromPanel() }
        panel.onCancel = { [weak self] in self?.closePanel() }
        self.panel = panel
        panel.centerOnPointerScreen()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func takeFromPanel() {
        panel?.setTaking(true)
        Task {
            do {
                let image = try await takePhoto()
                closePanel()
                let document = try await LibraryStore.shared.create(image: image, captureKind: "Camera")
                await EditorWindowController.shared.open(id: document.id)
            } catch {
                closePanel()
                report(error)
            }
        }
    }

    private func closePanel() {
        let closing = panel
        panel = nil
        closing?.onTake = nil
        closing?.onCancel = nil
        closing?.orderOut(nil)
        stopSession()
    }

    private func sessionFailed(_ error: CameraError) {
        guard activeSession != nil else { return }
        closePanel()
        report(error)
    }

    private func report(_ error: Error) {
        if let cameraError = error as? CameraError, cameraError == .cancelled { return }
        LibraryStore.shared.errorMessage = error.localizedDescription
    }
}
