import AppKit
import AVFoundation
import CoreMedia
import Observation
@preconcurrency import ScreenCaptureKit

extension RecordingResult {
    /// The default handler: selects the recording's folder in Finder.
    @MainActor
    static func revealInFinder(_ result: RecordingResult) {
        NSWorkspace.shared.activateFileViewerSelecting([result.directory])
    }
}

/// Records one target to ScreenCaptureKit and writes the screen, computer-audio and microphone files.
@MainActor
@Observable
final class ScreenRecorder {
    enum State: Equatable {
        case idle, recording, paused, finishing
    }

    /// Receives each saved recording. The swap point for importing recordings into the video library.
    var onFinish: @MainActor (RecordingResult) -> Void = { RecordingResult.revealInFinder($0) }
    /// Called once the recorder is idle again, after a stop, cancel or failure.
    var onEnd: (@MainActor () -> Void)?

    let options: RecordingOptions
    private(set) var state: State = .idle
    private(set) var microphoneActive = false

    private var stream: SCStream?
    private var sink: RecordingSink?
    private var timeline: RecordingTimeline?
    private var directory: URL?

    init(options: RecordingOptions = RecordingOptions()) {
        self.options = options
    }

    var isActive: Bool {
        state != .idle
    }

    var elapsed: TimeInterval {
        guard let timeline else { return 0 }
        return timeline.duration(at: RecordingTimeline.hostNow()).seconds
    }

    /// The audio sources this recording is capturing, for the recording bar's chips.
    var audioSources: [String] {
        var names: [String] = []
        if options.systemAudio { names.append("Computer audio") }
        if microphoneActive { names.append("Microphone") }
        return names
    }

    func start(target: RecordingTarget) async throws {
        guard state == .idle else { return }
        guard ScreenCapture.hasPermission else { throw CaptureError.permissionDenied }
        let microphoneGranted = options.microphone ? await Self.microphoneAccess() : false
        let origin = RecordingTimeline.hostNow()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let plan = try Self.plan(for: target, content: content)
        let width = Self.evenPixels(plan.size.width * plan.scale)
        let height = Self.evenPixels(plan.size.height * plan.scale)
        let frameRate = options.supportedFrameRate
        let directory = try RecordingLayout.makeDirectory()

        let sink = RecordingSink(directory: directory, width: width, height: height, frameRate: frameRate,
                                 origin: origin) { [weak self] error in
            Task { @MainActor in
                self?.streamFailed(error)
            }
        }
        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        if let sourceRect = plan.sourceRect {
            configuration.sourceRect = sourceRect
        }
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(frameRate))
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = options.showsPointer
        configuration.capturesAudio = options.systemAudio
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 2
        configuration.queueDepth = 6

        let stream = SCStream(filter: plan.filter, configuration: configuration, delegate: sink)
        var micActive = false
        do {
            try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue)
            if options.systemAudio {
                try stream.addStreamOutput(sink, type: .audio, sampleHandlerQueue: sink.queue)
            }
            if options.microphone {
                micActive = Self.startMicrophone(on: sink, granted: microphoneGranted, deviceID: options.microphoneDeviceID)
            }
            try await stream.startCapture()
        } catch {
            await sink.stopMicrophone()
            _ = sink.closeWriters().screen?.cancel()
            try? FileManager.default.removeItem(at: directory)
            throw error
        }

        self.stream = stream
        self.sink = sink
        self.timeline = RecordingTimeline(origin: origin)
        self.directory = directory
        self.microphoneActive = micActive
        state = .recording
    }

    func pause() {
        guard state == .recording, let sink else { return }
        let now = RecordingTimeline.hostNow()
        timeline?.pause(at: now)
        sink.pause(at: now)
        state = .paused
    }

    func resume() {
        guard state == .paused, let sink else { return }
        let now = RecordingTimeline.hostNow()
        timeline?.resume(at: now)
        sink.resume(at: now)
        state = .recording
    }

    func stop() async throws -> RecordingResult {
        guard state == .recording || state == .paused,
              let stream, let sink, let timeline, let directory else {
            throw RecordingError.notRecording
        }
        state = .finishing
        let duration = timeline.duration(at: RecordingTimeline.hostNow())
        try? await stream.stopCapture()
        await sink.stopMicrophone()
        let writers = sink.closeWriters()

        var screenFailure: Error?
        if let screen = writers.screen {
            do {
                try await screen.finish(at: duration)
            } catch {
                screenFailure = error
            }
        }
        var stemURLs: [AudioStem: URL] = [:]
        for (stem, writer) in writers.stems {
            do {
                try await writer.finish(at: duration)
                stemURLs[stem] = writer.url
            } catch {
                LibraryStore.shared.errorMessage = "The \(stem == .computer ? "computer" : "microphone") audio was not saved: \(error.localizedDescription)"
            }
        }

        guard let screen = writers.screen, screenFailure == nil else {
            reset()
            try? FileManager.default.removeItem(at: directory)
            onEnd?()
            throw screenFailure ?? RecordingError.noFrames
        }
        let result = RecordingResult(
            directory: directory,
            screenURL: screen.url,
            computerAudioURL: stemURLs[.computer],
            microphoneURL: stemURLs[.microphone],
            width: screen.width,
            height: screen.height,
            duration: duration.seconds,
            options: options)
        reset()
        onFinish(result)
        onEnd?()
        return result
    }

    /// Stops without saving anything.
    func cancel() {
        guard state == .recording || state == .paused else { return }
        let stream = stream
        let sink = sink
        let directory = directory
        reset()
        Task {
            try? await stream?.stopCapture()
            await sink?.stopMicrophone()
            if let writers = sink?.closeWriters() {
                writers.screen?.cancel()
                writers.stems.values.forEach { $0.cancel() }
            }
            if let directory {
                try? FileManager.default.removeItem(at: directory)
            }
        }
        onEnd?()
    }

    private func streamFailed(_ error: Error) {
        guard state == .recording || state == .paused else { return }
        LibraryStore.shared.errorMessage = "The recording stopped: \(error.localizedDescription)"
        Task {
            _ = try? await stop()
        }
    }

    private func reset() {
        state = .idle
        stream = nil
        sink = nil
        timeline = nil
        directory = nil
        microphoneActive = false
    }

    private struct CapturePlan {
        let filter: SCContentFilter
        let sourceRect: CGRect?
        /// Size in points.
        let size: CGSize
        let scale: CGFloat
    }

    private static func plan(for target: RecordingTarget, content: SCShareableContent) throws -> CapturePlan {
        let ownApplications = content.applications.filter { $0.processID == getpid() }
        switch target {
        case .window(let windowID):
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                throw RecordingError.targetUnavailable
            }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            return CapturePlan(filter: filter, sourceRect: nil, size: window.frame.size, scale: CGFloat(filter.pointPixelScale))
        case .display(let displayID):
            let display = try display(displayID, in: content)
            let filter = SCContentFilter(display: display, excludingApplications: ownApplications, exceptingWindows: [])
            return CapturePlan(filter: filter, sourceRect: nil, size: display.frame.size, scale: CGFloat(filter.pointPixelScale))
        case .region(let displayID, let rect):
            let display = try display(displayID, in: content)
            let clipped = rect.intersection(CGRect(origin: .zero, size: display.frame.size))
            guard !clipped.isNull, !clipped.isEmpty else { throw RecordingError.targetUnavailable }
            let filter = SCContentFilter(display: display, excludingApplications: ownApplications, exceptingWindows: [])
            return CapturePlan(filter: filter, sourceRect: clipped, size: clipped.size, scale: CGFloat(filter.pointPixelScale))
        }
    }

    private static func display(_ displayID: CGDirectDisplayID, in content: SCShareableContent) throws -> SCDisplay {
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw RecordingError.targetUnavailable
        }
        return display
    }

    /// H.264 needs even dimensions.
    private static func evenPixels(_ points: CGFloat) -> Int {
        max(2, Int(points) & ~1)
    }

    private static func microphoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    private static func startMicrophone(on sink: RecordingSink, granted: Bool, deviceID: String?) -> Bool {
        guard granted else {
            LibraryStore.shared.errorMessage = "Shnapp can't use the microphone, so this recording has no microphone audio. Allow it in System Settings → Privacy & Security → Microphone."
            return false
        }
        do {
            try sink.startMicrophone(deviceID: deviceID)
            return true
        } catch {
            LibraryStore.shared.errorMessage = "The microphone could not start: \(error.localizedDescription)"
            return false
        }
    }
}
