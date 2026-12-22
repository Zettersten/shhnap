import CoreGraphics
import Foundation

/// What a recording captures. Region and display targets read a display; a window target follows one window.
enum RecordingTarget {
    /// A rectangle in points, top-left origin, measured within the display.
    case region(displayID: CGDirectDisplayID, rect: CGRect)
    case display(CGDirectDisplayID)
    case window(CGWindowID)
}

struct RecordingOptions: Equatable {
    static let frameRates = [30, 60, 120]

    var systemAudio = false
    var microphone = false
    var microphoneDeviceID: String? = nil
    var showsPointer = true
    var frameRate = 30

    /// `frameRate` snapped to the nearest allowed value.
    var supportedFrameRate: Int {
        Self.frameRates.min { abs($0 - frameRate) < abs($1 - frameRate) } ?? 30
    }
}

struct RecordingResult {
    let directory: URL
    let screenURL: URL
    let computerAudioURL: URL?
    let microphoneURL: URL?
    let width: Int
    let height: Int
    /// Seconds of recording, excluding paused time.
    let duration: TimeInterval
    let options: RecordingOptions
}

enum AudioStem: Hashable {
    case computer
    case microphone

    var fileName: String {
        switch self {
        case .computer: RecordingLayout.computerAudioFileName
        case .microphone: RecordingLayout.microphoneFileName
        }
    }
}

enum RecordingLayout {
    static let screenFileName = "screen.mp4"
    static let computerAudioFileName = "computer-audio.m4a"
    static let microphoneFileName = "microphone.m4a"

    static var root: URL {
        FileManager.default.temporaryDirectory.appending(path: "ShnappRecordings", directoryHint: .isDirectory)
    }

    static func makeDirectory(in root: URL = RecordingLayout.root, id: UUID = UUID()) throws -> URL {
        let directory = root.appending(path: id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

enum RecordingError: LocalizedError {
    case targetUnavailable
    case noFrames
    case notRecording
    case microphoneUnavailable
    case writerFailed(String)

    var errorDescription: String? {
        switch self {
        case .targetUnavailable:
            "The window or display to record is no longer available."
        case .noFrames:
            "The recording ended before any video arrived."
        case .notRecording:
            "No recording is in progress."
        case .microphoneUnavailable:
            "No microphone is available."
        case .writerFailed(let reason):
            "The recording could not be written: \(reason)"
        }
    }
}
