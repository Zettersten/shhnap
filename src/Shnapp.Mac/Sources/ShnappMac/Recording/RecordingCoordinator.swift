import AppKit
import Observation

/// Starts, stops and tracks the one recording Shnapp can run at a time. Entry points: global hotkeys and the menu bar.
@MainActor
@Observable
final class RecordingCoordinator {
    static let shared = RecordingCoordinator()

    /// Options for the next recording. Settings will set these.
    var options = RecordingOptions()
    /// Receives each saved recording. The swap point for importing recordings into the video library.
    var onFinish: @MainActor (RecordingResult) -> Void = { RecordingResult.revealInFinder($0) }
    private(set) var recorder: ScreenRecorder?
    private var bar: RecordingBarController?
    private var starting = false

    var isRecording: Bool {
        recorder?.isActive ?? false
    }

    func start(_ mode: CaptureMode) {
        guard !isRecording, !starting else { return }
        let settings = SettingsStore.current
        options = RecordingOptions(
            systemAudio: settings.videoCaptureSystemAudio,
            microphone: settings.videoCaptureMicrophone,
            microphoneDeviceID: settings.videoMicrophoneSourceId,
            showsPointer: settings.videoCaptureCursor,
            frameRate: settings.videoFrameRate ?? 30)
        guard ScreenCapture.hasPermission else {
            ScreenCapture.requestPermission()
            LibraryStore.shared.errorMessage = CaptureError.permissionDenied.errorDescription
            NSApp.activate()
            return
        }
        starting = true
        Task {
            defer { starting = false }
            do {
                try await begin(mode)
            } catch {
                LibraryStore.shared.errorMessage = error.localizedDescription
            }
        }
    }

    func stop() {
        guard let recorder, recorder.state == .recording || recorder.state == .paused else { return }
        Task {
            do {
                _ = try await recorder.stop()
            } catch {
                LibraryStore.shared.errorMessage = error.localizedDescription
            }
        }
    }

    func cancel() {
        recorder?.cancel()
    }

    private func begin(_ mode: CaptureMode) async throws {
        let target: RecordingTarget
        let screen: NSScreen
        if mode == .display {
            screen = Self.screenUnderPointer()
            guard let displayID = ScreenCapture.displayID(of: screen) else { throw CaptureError.noDisplay }
            target = .display(displayID)
        } else {
            guard let picked = try await CaptureCoordinator.shared.pickArea(mode, shortcut: HotKeys.videoShortcut(for: mode)) else { return }
            screen = picked.screen
            if let windowID = picked.area.windowID {
                target = .window(windowID)
            } else {
                guard let displayID = ScreenCapture.displayID(of: screen) else { throw CaptureError.noDisplay }
                target = .region(displayID: displayID, rect: picked.area.rect)
            }
        }

        let recorder = ScreenRecorder(options: options)
        recorder.onFinish = onFinish
        recorder.onEnd = { [weak self] in
            self?.ended()
        }
        try await recorder.start(target: target)
        self.recorder = recorder
        bar = RecordingBarController(recorder: recorder, screen: screen)
        HotKeys.registerEscape()
    }

    private func ended() {
        bar?.close()
        bar = nil
        HotKeys.unregisterEscape()
    }

    private static func screenUnderPointer() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
}
