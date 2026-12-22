import AVFoundation
import CoreGraphics
import Foundation
import Observation

/// What the timeline and properties panel have selected.
enum VideoSelection: Hashable {
    case segment(UUID)
    case overlay(UUID)
    case audio(UUID)
    case image(UUID)
    case text(UUID)
    case transition(UUID)
}

enum VideoClipKind: Hashable {
    case base
    case overlay
    case audio
    case image
    case text
}

/// How a message in the editor reads: neutral guidance, a finished action, or a failure to act on.
enum VideoNoticeTone: Hashable {
    case info
    case success
    case failure
}

/// One clip as the timeline draws it. `selection` is what clicking it selects.
struct VideoTimelineClip: Identifiable, Hashable {
    var id: UUID
    var rowID: UUID
    var start: VideoTime
    var end: VideoTime
    var kind: VideoClipKind
    var label: String
    var selection: VideoSelection
}

/// Cut between touching clips on one row, where a transition can sit.
struct VideoTimelineCut: Identifiable, Hashable {
    var id: String { "\(lane.rawValue):\(outgoing):\(incoming)" }
    var rowID: UUID
    var time: VideoTime
    var lane: VideoTransitionLane
    var outgoing: UUID
    var incoming: UUID
    var transition: VideoTransition?
}

/// Transient timeline drag: where a clip is drawn until the pointer is released.
struct VideoDragPreview: Equatable {
    var clipID: UUID
    var start: VideoTime
    var end: VideoTime
}

/// Transient canvas drag: the bounds before the drag and the bounds being drawn.
struct VideoCanvasDrag: Equatable {
    var selection: VideoSelection
    var origin: VideoRect
    var draft: VideoRect
}

/// Owns one open video project: edits with undo and redo, saves through Core, the preview, and playback.
/// Each edit is applied at once, and Core validates the result on save. If Core rejects it, the editor shows the message and goes back to the last accepted project.
@MainActor
@Observable
final class VideoEditorModel {
    let root: URL
    private(set) var project: VideoProject
    private(set) var undoStack: [VideoProject] = []
    private(set) var redoStack: [VideoProject] = []
    var selection: VideoSelection?
    var playhead: VideoTime = .zero
    var pixelsPerSecond: Double = 80
    var snappingEnabled = true
    var markIn: VideoTime?
    var markOut: VideoTime?
    var previewImage: CGImage?
    var isPlaying = false
    var message: String?
    var messageTone: VideoNoticeTone = .info
    var exportProgress: Double?
    var railVisible = true
    var propertiesVisible = true
    var defaultTransition: VideoTransitionEffect = .fade
    var defaultTransitionDuration: VideoTime = VideoTime(seconds: 1)
    /// Timeline drag in progress: the clip drawn at its preview position until the drag ends.
    var dragPreview: VideoDragPreview?
    /// Canvas drag in progress: the selected visual's bounds before the drag and while it is dragged.
    var canvasDrag: VideoCanvasDrag?

    private var lastAccepted: VideoProject
    private var lastEditName: String?
    private var lastEditDate: Date = .distantPast
    private var saveQueue: Task<Void, Never>?
    private let renderer: VideoRenderer
    private var wantedFrame: (time: VideoTime, project: VideoProject)?
    private var frameTask: Task<Void, Never>?
    private var player: AVPlayer?
    private var playbackAudioSignature: [VideoAudioSegment] = []
    private var playbackTask: Task<Void, Never>?
    private var playbackOrigin: (time: VideoTime, date: Date) = (.zero, .now)
    private static let historyLimit = 100

    init(root: URL, project: VideoProject) {
        self.root = root
        self.project = project
        self.lastAccepted = project
        self.renderer = VideoRenderer(root: root)
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var duration: VideoTime { project.duration }
    var frameStep: VideoTime { VideoTime(ticks: VideoTime.ticksPerSecond / Int64(project.frameRate)) }

    // MARK: Edits

    /// Applies one undoable edit. Returns false when nothing changed or the edit was refused, and shows why.
    /// Edits with the same name in quick succession (typing, dragging a field) share one undo step.
    @discardableResult
    func edit(_ name: String, coalesce: Bool = false, _ change: (inout VideoProject) throws -> Void) -> Bool {
        var next = project
        do {
            try change(&next)
        } catch {
            notify(error.localizedDescription, .failure)
            return false
        }
        next.pruneAfterEdit()
        if next.changesLockedTrack(comparedTo: project) {
            notify("Unlock the track before changing its clips.", .info)
            return false
        }
        guard next != project else { return false }
        let merges = coalesce && name == lastEditName && Date.now.timeIntervalSince(lastEditDate) < 1
        if !merges {
            undoStack.append(project)
            if undoStack.count > Self.historyLimit { undoStack.removeFirst() }
        }
        redoStack.removeAll()
        lastEditName = name
        lastEditDate = .now
        apply(next)
        return true
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(project)
        apply(previous)
    }

    /// Shows a message in the editor's toast. Success messages fade out on their own; failures stay until dismissed.
    func notify(_ text: String, _ tone: VideoNoticeTone) {
        message = text
        messageTone = tone
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(project)
        apply(next)
    }

    private func apply(_ next: VideoProject) {
        project = next
        selectionIfMissing()
        persist(next)
        showFrame()
    }

    private func selectionIfMissing() {
        guard let selection else { return }
        if !contains(selection) { self.selection = nil }
    }

    private func contains(_ selection: VideoSelection) -> Bool {
        switch selection {
        case .segment(let id): project.videoSegments.contains { $0.id == id }
        case .overlay(let id): project.videoOverlays.contains { $0.id == id }
        case .audio(let id): project.audioSegments.contains { $0.id == id }
        case .image(let id): project.imageOverlays.contains { $0.id == id }
        case .text(let id): project.textOverlays.contains { $0.id == id }
        case .transition(let id): project.transitions.contains { $0.id == id }
        }
    }

    /// Saves in order on a background task. A rejected save returns the editor to the last accepted project.
    func waitForSaves() async {
        await saveQueue?.value
    }

    /// Saves in order on a background task. A rejected save returns the editor to the last accepted project.
    private func persist(_ snapshot: VideoProject) {
        let previous = saveQueue
        let root = root
        saveQueue = Task { [weak self] in
            _ = await previous?.value
            do {
                try await VideoImport.save(root: root, project: snapshot)
                self?.lastAccepted = snapshot
            } catch {
                guard let self else { return }
                self.notify("Core rejected the edit: \(error.localizedDescription)", .failure)
                if self.project == snapshot {
                    self.project = self.lastAccepted
                    self.undoStack.removeAll()
                    self.redoStack.removeAll()
                    self.showFrame()
                }
            }
        }
    }

    func rename(_ title: String) {
        edit("Rename") { try $0.rename(title) }
    }

    // MARK: Selection queries for the timeline and properties

    /// Every row in timeline order, visual rows first from top to bottom, then audio.
    var rows: [UUID] {
        VideoTracks.visualRows(project) + VideoTracks.audioRows(project)
    }

    func clips(in row: UUID) -> [VideoTimelineClip] {
        if VideoTracks.isAudio(project, row) {
            return project.audioSegments.filter { $0.assetId == row }.map {
                VideoTimelineClip(id: $0.id, rowID: row, start: $0.start, end: $0.end, kind: .audio,
                                  label: assetName($0.assetId), selection: .audio($0.id))
            }
        }
        if row == .coreEmpty {
            return project.videoSegments.map {
                VideoTimelineClip(id: $0.id, rowID: row, start: $0.start, end: $0.end, kind: .base,
                                  label: assetName($0.assetId), selection: .segment($0.id))
            }
        }
        var clips: [VideoTimelineClip] = []
        clips += project.videoOverlays.filter { VideoTracks.layer($0) == row }.map {
            VideoTimelineClip(id: $0.id, rowID: row, start: $0.start, end: $0.end, kind: .overlay,
                              label: assetName($0.assetId), selection: .overlay($0.id))
        }
        clips += project.imageOverlays.filter { VideoTracks.layer($0) == row }.map {
            VideoTimelineClip(id: $0.id, rowID: row, start: $0.start, end: $0.end, kind: .image,
                              label: assetName($0.assetId), selection: .image($0.id))
        }
        clips += project.textOverlays.filter { VideoTracks.layer($0) == row }.map {
            VideoTimelineClip(id: $0.id, rowID: row, start: $0.start, end: $0.end, kind: .text,
                              label: $0.text.replacingOccurrences(of: "\n", with: " "), selection: .text($0.id))
        }
        return clips.sorted { $0.start < $1.start }
    }

    /// Cuts on one row where two clips touch, so a transition can be placed there.
    func cuts(in row: UUID) -> [VideoTimelineCut] {
        let rowClips = clips(in: row)
        var cuts: [VideoTimelineCut] = []
        let lane: VideoTransitionLane = row == .coreEmpty ? .video : rowLane(row)
        for (left, right) in zip(rowClips, rowClips.dropFirst()) where left.end == right.start {
            let transition = project.transitions.first {
                $0.lane == lane && $0.outgoingId == left.id && $0.incomingId == right.id
            }
            cuts.append(VideoTimelineCut(rowID: row, time: left.end, lane: lane, outgoing: left.id,
                                         incoming: right.id, transition: transition))
        }
        return cuts
    }

    private func rowLane(_ row: UUID) -> VideoTransitionLane {
        if project.videoOverlays.contains(where: { VideoTracks.layer($0) == row }) { return .videoOverlay }
        if project.imageOverlays.contains(where: { VideoTracks.layer($0) == row }) { return .image }
        return .text
    }

    func clip(for selection: VideoSelection) -> VideoTimelineClip? {
        for row in rows {
            if let clip = clips(in: row).first(where: { $0.selection == selection }) { return clip }
        }
        return nil
    }

    func assetName(_ id: UUID) -> String {
        guard let asset = project.asset(id: id) else { return "Clip" }
        if let name = asset.displayName { return name }
        switch asset.kind {
        case .recording: return "Recording"
        case .computerAudio: return "Computer audio"
        case .microphoneAudio: return "Microphone"
        case .importedAudio: return "Audio"
        case .image: return "Image"
        case .importedVideo: return "Video"
        }
    }

    // MARK: Playhead and snapping

    func seek(to time: VideoTime) {
        let limit = max(duration, .zero)
        playhead = min(max(time, .zero), limit)
        if isPlaying {
            playbackOrigin = (playhead, .now)
            if let player {
                let target = playhead.cmTime
                Task { [weak self] in
                    _ = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                    if self?.isPlaying == true { player.play() }
                }
            }
        }
        showFrame()
    }

    func step(frames: Int) {
        seek(to: playhead + VideoTime(ticks: frameStep.ticks * Int64(frames)))
    }

    /// Nearest clip edge, playhead, or project end within a few screen pixels, when snapping is on.
    func snapped(_ time: VideoTime, excluding excluded: UUID? = nil) -> VideoTime {
        guard snappingEnabled else { return time }
        let threshold = VideoTime(seconds: 8 / pixelsPerSecond)
        var best = time
        var bestDistance = threshold.ticks + 1
        var candidates: [VideoTime] = [playhead, .zero, duration]
        for row in rows {
            for clip in clips(in: row) where clip.id != excluded {
                candidates.append(clip.start)
                candidates.append(clip.end)
            }
        }
        for candidate in candidates {
            let distance = abs((candidate - time).ticks)
            if distance <= threshold.ticks && distance < bestDistance {
                best = candidate
                bestDistance = distance
            }
        }
        return best
    }

    func zoom(by factor: Double) {
        pixelsPerSecond = min(max(pixelsPerSecond * factor, 8), 600)
    }

    func setMarkIn() { markIn = playhead }
    func setMarkOut() { markOut = playhead }

    // MARK: Frames

    /// Renders the frame at the playhead. Requests coalesce, so only the latest frame is drawn.
    func showFrame() {
        wantedFrame = (playhead, project)
        if frameTask == nil {
            frameTask = Task { await drainFrames() }
        }
    }

    private func drainFrames() async {
        while let request = wantedFrame {
            wantedFrame = nil
            if let image = try? await renderer.previewImage(request.project, at: request.time) {
                previewImage = image
            }
        }
        frameTask = nil
    }

    // MARK: Playback

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard duration > .zero else { return }
        if playhead >= duration { playhead = .zero }
        isPlaying = true
        playbackOrigin = (playhead, .now)
        Task { await startAudio() }
        playbackTask?.cancel()
        playbackTask = Task { await runPlayback() }
    }

    func pause() {
        isPlaying = false
        playbackTask?.cancel()
        playbackTask = nil
        player?.pause()
    }

    /// Reverse playback has no audio here; it steps back in real time (J).
    func reverse() {
        isPlaying = false
        playbackTask?.cancel()
        player?.pause()
        playbackTask = Task { [weak self] in
            while let model = self, !Task.isCancelled, model.playhead > .zero {
                try? await Task.sleep(for: .milliseconds(33))
                model.seek(to: model.playhead - VideoTime(seconds: 0.033))
            }
        }
    }

    private func startAudio() async {
        if player == nil || playbackAudioSignature != project.audioSegments {
            do {
                let (composition, mix) = try await VideoAudio.composition(root: root, project: project)
                let item = AVPlayerItem(asset: composition)
                item.audioMix = mix
                player = AVPlayer(playerItem: item)
                playbackAudioSignature = project.audioSegments
            } catch {
                notify("Audio could not be prepared: \(error.localizedDescription)", .failure)
                return
            }
        }
        guard isPlaying else { return }
        _ = await player?.seek(to: playhead.cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        if isPlaying { player?.play() }
    }

    private func runPlayback() async {
        let frame = Duration.milliseconds(1000 / max(project.frameRate, 1) / 2)
        while isPlaying, !Task.isCancelled {
            try? await Task.sleep(for: frame)
            let elapsed = Date.now.timeIntervalSince(playbackOrigin.date)
            let next = playbackOrigin.time + VideoTime(seconds: elapsed)
            if next >= duration {
                playhead = duration
                pause()
                showFrame()
                return
            }
            playhead = next
            showFrame()
        }
    }

    // MARK: Export

    /// Renders the current project to an MP4 at `url`. Progress and the result go to `exportProgress` and `message`.
    func export(to url: URL) {
        let snapshot = project
        let root = root
        exportProgress = 0
        Task {
            do {
                try await VideoExporter.export(root: root, project: snapshot, to: url) { fraction in
                    Task { @MainActor in self.exportProgress = fraction }
                }
                exportProgress = nil
                notify("Exported \(url.lastPathComponent).", .success)
            } catch {
                exportProgress = nil
                notify("Export failed: \(error.localizedDescription)", .failure)
            }
        }
    }
}
