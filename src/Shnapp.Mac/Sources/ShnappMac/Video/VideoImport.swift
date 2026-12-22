import Foundation

/// What a finished recording hands to the video editor. Its fields follow `RecordingResult`.
/// The files are copied into the project, so the recorder can delete its temporary folder afterwards.
/// `width`, `height`, and `duration` are fallbacks used only when a file cannot be probed.
struct VideoRecordingInput: Sendable {
    var title: String
    var screenURL: URL
    var computerAudioURL: URL?
    var microphoneURL: URL?
    var frameRate: Int
    var width: Int
    var height: Int
    var duration: TimeInterval
}

/// Creates projects from recordings and adds imported media to them. Core does the validation and the saving.
enum VideoImport {
    static let supportedFrameRates = [30, 60, 120]

    /// Creates and saves a project for a finished recording. The screen track and any stems are probed for duration and size.
    static func createProject(root: URL, from input: VideoRecordingInput, id: UUID = UUID()) async throws -> VideoProject {
        let directory = try await Task.detached { try CoreBridge.prepareVideoProjectDirectory(root: root, id: id) }.value
        do {
            let screenTarget = directory.appending(path: "source.mp4")
            if input.screenURL.pathExtension.lowercased() == "mp4" {
                try FileManager.default.copyItem(at: input.screenURL, to: screenTarget)
            } else {
                try await VideoMedia.writeMP4(from: input.screenURL, to: screenTarget)
            }
            let screen = try await VideoMedia.probe(screenTarget)

            var computerPath: String?
            if let url = input.computerAudioURL {
                try VideoMedia.writeWAV(from: url, to: directory.appending(path: "source.system.wav"))
                computerPath = "source.system.wav"
            }
            var microphonePath: String?
            if let url = input.microphoneURL {
                try VideoMedia.writeWAV(from: url, to: directory.appending(path: "source.microphone.wav"))
                microphonePath = "source.microphone.wav"
            }

            let request = VideoCreateRequest(
                id: id,
                title: normalizedTitle(input.title),
                width: screen.width > 0 ? screen.width : input.width,
                height: screen.height > 0 ? screen.height : input.height,
                frameRate: supportedFrameRates.contains(input.frameRate) ? input.frameRate : 30,
                duration: screen.duration,
                recordingPath: "source.mp4",
                computerAudioPath: computerPath,
                microphoneAudioPath: microphonePath)
            return try await Task.detached { try CoreBridge.createVideoProject(root: root, request: request) }.value
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    /// Copies a media file into the project as a new immutable asset and returns it. The asset is not in the timeline yet.
    /// Formats Core does not accept are converted first: WAV for audio, MP4 for video, and PNG for images.
    static func importMedia(root: URL, project: VideoProject, kind: VideoAssetKind, source: URL) async throws -> VideoAsset {
        let work = FileManager.default.temporaryDirectory
            .appending(path: "shnapp-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let extensionName = source.pathExtension.lowercased()
        var file = source
        var duration = VideoTime.zero
        switch kind {
        case .importedVideo:
            if extensionName != "mp4" {
                file = work.appending(path: "clip.mp4")
                try await VideoMedia.writeMP4(from: source, to: file)
            }
            duration = try await VideoMedia.probe(file).duration
        case .importedAudio:
            if !["wav", "mp3", "flac"].contains(extensionName) {
                file = work.appending(path: "audio.wav")
                try VideoMedia.writeWAV(from: source, to: file)
            }
            duration = try await VideoMedia.probe(file).duration
        case .image:
            if !["png", "jpg", "jpeg"].contains(extensionName) {
                file = work.appending(path: "image.png")
                try VideoMedia.writePNG(from: source, to: file)
            }
        case .recording, .computerAudio, .microphoneAudio:
            throw VideoEditError("Recordings are created from a finished capture, not imported.")
        }

        let request = VideoImportRequest(project: project, kind: kind, sourcePath: file.path, duration: duration)
        var asset = try await Task.detached { try CoreBridge.importVideoAsset(root: root, request: request) }.value
        asset.displayName = try? VideoTitle.normalize(String(source.lastPathComponent.prefix(VideoTitle.maximumLength)))
        return asset
    }

    /// Saves a project with new assets and timeline edits. Core validates; the caller keeps its copy on failure.
    static func save(root: URL, project: VideoProject) async throws {
        try await Task.detached { try CoreBridge.saveVideoProject(root: root, project: project) }.value
    }

    static func normalizedTitle(_ title: String) -> String {
        let trimmed = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(VideoTitle.maximumLength))
        if let valid = try? VideoTitle.normalize(trimmed) { return valid }
        return "Recording \(Date.now.formatted(date: .abbreviated, time: .shortened))"
    }
}
