import CoreGraphics
import Foundation

/// Editor commands used by the title bar, timeline, rail, and properties panel. Each is one undoable edit.
extension VideoEditorModel {
    // MARK: Adding media

    func addText() {
        let at = playhead
        let id = UUID()
        let width = Double(project.width)
        let height = Double(project.height)
        let overlay = VideoTextOverlay(
            id: id, start: at, duration: VideoTime(seconds: 3), text: "Text",
            bounds: VideoRect(x: width * 0.1, y: height * 0.4, width: width * 0.8, height: height * 0.2),
            fontSize: 64, fontFamily: "Helvetica Neue")
        if edit("Add text", { $0.addTextOverlay(overlay) }) {
            selection = .text(id)
        }
    }

    func addImage(from url: URL) {
        let at = playhead
        guard let image = ImageFiles.readImage(at: url) else {
            notify("\(url.lastPathComponent) is not a readable image.", .failure)
            return
        }
        let bounds = fittedBounds(width: image.width, height: image.height)
        insertImported(url, kind: .image) { project, asset in
            project.assets.append(asset)
            project.addImageOverlay(VideoImageOverlay(
                id: UUID(), assetId: asset.id, start: at, duration: VideoTime(seconds: 5), bounds: bounds))
        }
    }

    func addVideo(from url: URL) {
        let at = playhead
        Task {
            do {
                let info = try await VideoMedia.probe(url)
                let bounds = fittedBounds(width: info.width, height: info.height)
                insertImported(url, kind: .importedVideo) { project, asset in
                    _ = try project.addVideoOverlay(asset: asset, at: at, bounds: bounds)
                }
            } catch {
                notify(error.localizedDescription, .failure)
            }
        }
    }

    func importAudio(from url: URL) {
        let at = playhead
        insertImported(url, kind: .importedAudio) { project, asset in
            project.assets.append(asset)
            project.addAudioSegment(VideoAudioSegment(
                id: UUID(), assetId: asset.id, start: at, sourceIn: .zero, sourceOut: asset.duration))
        }
    }

    /// Copies a file into the project as an asset, then applies `placement` in one edit.
    private func insertImported(_ url: URL, kind: VideoAssetKind,
                                _ placement: @escaping (inout VideoProject, VideoAsset) throws -> Void) {
        let snapshot = project
        let root = root
        Task {
            do {
                let asset = try await VideoImport.importMedia(root: root, project: snapshot, kind: kind, source: url)
                edit("Import", { try placement(&$0, asset) })
            } catch {
                notify("Import failed: \(error.localizedDescription)", .failure)
            }
        }
    }

    /// Fits media into half the canvas in each direction and centers it. Media is never scaled up.
    func fittedBounds(width: Int, height: Int) -> VideoRect {
        let canvasWidth = Double(project.width)
        let canvasHeight = Double(project.height)
        let mediaWidth = Double(max(width, 1))
        let mediaHeight = Double(max(height, 1))
        let scale = min(1, canvasWidth * 0.5 / mediaWidth, canvasHeight * 0.5 / mediaHeight)
        let boxWidth = mediaWidth * scale
        let boxHeight = mediaHeight * scale
        return VideoRect(x: (canvasWidth - boxWidth) / 2, y: (canvasHeight - boxHeight) / 2,
                         width: boxWidth, height: boxHeight)
    }

    // MARK: Split, delete, cut

    /// Splits the selected clip at the playhead, or every clip under the playhead when nothing is selected.
    func splitAtPlayhead() {
        let time = playhead
        edit("Split") { project in
            if let selection, let clip = clips(in: project, selection) {
                guard clip.start < time, time < clip.end else { throw VideoEditError("Move the playhead inside the selected clip.") }
                try split(&project, clip, at: time)
                return
            }
            for segment in project.videoSegments where segment.start < time && time < segment.end {
                _ = try project.splitVideoSegment(segment.id, at: time)
            }
            for overlay in project.videoOverlays where overlay.start < time && time < overlay.end {
                _ = try project.splitVideoOverlay(overlay.id, at: time)
            }
            for audio in project.audioSegments where audio.start < time && time < audio.end {
                _ = try project.splitAudioSegment(audio.id, at: time)
            }
            for image in project.imageOverlays where image.start < time && time < image.end {
                _ = try project.splitImageOverlay(image.id, at: time)
            }
            for text in project.textOverlays where text.start < time && time < text.end {
                _ = try project.splitTextOverlay(text.id, at: time)
            }
        }
    }

    private func clips(in project: VideoProject, _ selection: VideoSelection) -> (start: VideoTime, end: VideoTime, selection: VideoSelection)? {
        switch selection {
        case .segment(let id): project.videoSegments.first { $0.id == id }.map { ($0.start, $0.end, selection) }
        case .overlay(let id): project.videoOverlays.first { $0.id == id }.map { ($0.start, $0.end, selection) }
        case .audio(let id): project.audioSegments.first { $0.id == id }.map { ($0.start, $0.end, selection) }
        case .image(let id): project.imageOverlays.first { $0.id == id }.map { ($0.start, $0.end, selection) }
        case .text(let id): project.textOverlays.first { $0.id == id }.map { ($0.start, $0.end, selection) }
        case .transition: nil
        }
    }

    private func split(_ project: inout VideoProject, _ clip: (start: VideoTime, end: VideoTime, selection: VideoSelection), at time: VideoTime) throws {
        switch clip.selection {
        case .segment(let id): _ = try project.splitVideoSegment(id, at: time)
        case .overlay(let id): _ = try project.splitVideoOverlay(id, at: time)
        case .audio(let id): _ = try project.splitAudioSegment(id, at: time)
        case .image(let id): _ = try project.splitImageOverlay(id, at: time)
        case .text(let id): _ = try project.splitTextOverlay(id, at: time)
        case .transition: break
        }
    }

    /// Deletes the selection. With `ripple`, the selected clip's time is removed from every track (Shift+Delete).
    func deleteSelection(ripple: Bool = false) {
        guard let selection else { return }
        if ripple, let clip = clip(for: selection) {
            if edit("Delete and close gap", { try $0.cutRange(start: clip.start, end: clip.end) }) {
                self.selection = nil
            }
            return
        }
        let applied = edit("Delete") { project in
            switch selection {
            case .segment(let id): _ = try project.deleteVideoSegment(id)
            case .overlay(let id): project.deleteVideoOverlay(id)
            case .audio(let id): project.deleteAudioSegment(id)
            case .image(let id): project.deleteImageOverlay(id)
            case .text(let id): project.deleteTextOverlay(id)
            case .transition(let id): project.deleteTransition(id)
            }
        }
        if applied { self.selection = nil }
    }

    /// Cuts the marked range `I`..`O` from every track and closes the gap.
    func cutMarkedRange() {
        guard let start = markIn, let end = markOut, start < end else {
            notify("Mark a range with I and O first.", .info)
            return
        }
        if edit("Cut range", { try $0.cutRange(start: start, end: end) }) {
            markIn = nil
            markOut = nil
        }
    }

    // MARK: Transitions

    func addTransition(at cut: VideoTimelineCut, effect: VideoTransitionEffect? = nil, duration: VideoTime? = nil) {
        let applied = edit("Add transition") {
            _ = try $0.addTransition(lane: cut.lane, outgoingID: cut.outgoing, incomingID: cut.incoming,
                                     effect: effect ?? defaultTransition, duration: duration ?? defaultTransitionDuration)
        }
        if applied, let id = project.transitions.last?.id { selection = .transition(id) }
    }

    func updateTransition(_ transition: VideoTransition) {
        edit("Change transition") { _ = try $0.updateTransition(transition) }
    }

    func removeTransition(_ id: UUID) {
        if edit("Remove transition", { $0.deleteTransition(id) }) { selection = nil }
    }

    func applyDipToBlack(at cut: VideoTimelineCut) {
        guard cut.lane == .video else { return }
        edit("Dip to black") { _ = try $0.applyDipToBlackAtCut(cut.outgoing, durationPerSide: VideoTime(seconds: 0.5)) }
    }

    // MARK: Tracks

    func toggleLock(_ row: UUID) {
        edit("Lock track") { $0.setTrackLocked(row, locked: !$0.lockedTrackIds.contains(row)) }
    }

    func toggleVisible(_ row: UUID) {
        edit("Show or hide track") { $0.setLayerVisible(row, visible: $0.hiddenLayerIds.contains(row)) }
    }

    func toggleMute(_ row: UUID) {
        let muted = project.audioSegments.filter { $0.assetId == row }.allSatisfy(\.muted)
        edit("Mute track") { $0.setAudioTrackMuted(assetID: row, muted: !muted) }
    }

    func moveRow(_ row: UUID, to target: UUID, after: Bool) {
        edit("Reorder tracks") { $0.moveTrack(row, target: target, after: after) }
    }

    func moveLayer(_ id: UUID, direction: Int) {
        edit("Reorder layer") { project in
            if project.videoOverlays.contains(where: { $0.id == id }) {
                project.moveVideoOverlayLayer(id, direction: direction)
            } else {
                project.moveImageLayer(id, direction: direction)
            }
        }
    }

    // MARK: Timeline gestures

    /// The span a clip may occupy without overlapping its neighbours on the same track.
    func freeSpan(for clip: VideoTimelineClip) -> (earliest: VideoTime, latest: VideoTime) {
        let neighbours = clips(in: clip.rowID).filter { $0.id != clip.id }
        let before = neighbours.filter { $0.end <= clip.start }.map(\.end).max() ?? .zero
        let after = neighbours.filter { $0.start >= clip.end }.map(\.start).min() ?? VideoTime(seconds: 7 * 86_400)
        return (before, after)
    }

    /// Moves a clip so it starts at `start`, keeping it off its track neighbours and on the timeline.
    func moveClip(_ clip: VideoTimelineClip, to start: VideoTime) {
        let span = freeSpan(for: clip)
        let length = clip.end - clip.start
        var target = min(max(start, span.earliest), span.latest - length)
        target = max(target, .zero)
        let delta = target - clip.start
        guard delta != .zero else { return }
        edit("Move clip") { project in
            switch clip.selection {
            case .segment(let id): _ = project.moveVideoSegment(id, start: target)
            case .overlay(let id): project.moveVideoOverlay(id, start: target)
            case .audio(let id): project.moveAudioSegment(id, start: target)
            case .image(let id):
                if var item = project.imageOverlays.first(where: { $0.id == id }) {
                    item.start = target
                    project.updateImageOverlay(item)
                }
            case .text(let id):
                if var item = project.textOverlays.first(where: { $0.id == id }) {
                    item.start = target
                    project.updateTextOverlay(item)
                }
            case .transition: break
            }
        }
    }

    /// Trims one edge of a clip to `time` on the timeline. The clip keeps its source material and never grows past its file.
    func trimClip(_ clip: VideoTimelineClip, leading: Bool, to time: VideoTime) {
        let span = freeSpan(for: clip)
        let minimumLength = VideoTime(seconds: 0.1)
        if leading {
            let limit = min(max(time, span.earliest, .zero), clip.end - minimumLength)
            let delta = limit - clip.start
            guard delta != .zero else { return }
            edit("Trim start") { project in
                switch clip.selection {
                case .segment(let id):
                    guard var segment = project.videoSegments.first(where: { $0.id == id }) else { return }
                    let newSourceIn = segment.sourceIn + delta
                    guard newSourceIn >= .zero else { return }
                    segment.start = limit
                    segment.sourceIn = newSourceIn
                    project.updateVideoSegment(segment)
                case .overlay(let id):
                    guard let overlay = project.videoOverlays.first(where: { $0.id == id }) else { return }
                    var item = overlay
                    item.start = limit
                    item.sourceIn = overlay.sourceIn + delta
                    project.updateVideoOverlay(item)
                case .audio(let id):
                    guard var segment = project.audioSegments.first(where: { $0.id == id }) else { return }
                    segment.start = limit
                    segment.sourceIn = segment.sourceIn + delta
                    guard segment.sourceIn >= .zero else { return }
                    project.updateAudioSegment(segment)
                case .image(let id):
                    guard var item = project.imageOverlays.first(where: { $0.id == id }) else { return }
                    item.duration = item.end - limit
                    item.start = limit
                    project.updateImageOverlay(item)
                case .text(let id):
                    guard var item = project.textOverlays.first(where: { $0.id == id }) else { return }
                    item.duration = item.end - limit
                    item.start = limit
                    project.updateTextOverlay(item)
                case .transition: break
                }
            }
        } else {
            let limit = max(min(time, span.latest), clip.start + minimumLength)
            let delta = limit - clip.end
            guard delta != .zero else { return }
            edit("Trim end") { project in
                switch clip.selection {
                case .segment(let id):
                    guard var segment = project.videoSegments.first(where: { $0.id == id }) else { return }
                    let newSourceOut = segment.sourceOut + delta
                    guard let asset = project.asset(id: segment.assetId), newSourceOut <= asset.duration else { return }
                    segment.sourceOut = newSourceOut
                    project.updateVideoSegment(segment)
                case .overlay(let id):
                    guard let overlay = project.videoOverlays.first(where: { $0.id == id }),
                          let asset = project.asset(id: overlay.assetId),
                          overlay.sourceOut + delta <= asset.duration else { return }
                    project.trimVideoOverlay(id, sourceIn: overlay.sourceIn, sourceOut: overlay.sourceOut + delta)
                case .audio(let id):
                    guard let segment = project.audioSegments.first(where: { $0.id == id }),
                          let asset = project.asset(id: segment.assetId),
                          segment.sourceOut + delta <= asset.duration else { return }
                    project.trimAudioSegment(id, sourceIn: segment.sourceIn, sourceOut: segment.sourceOut + delta)
                case .image(let id):
                    guard var item = project.imageOverlays.first(where: { $0.id == id }) else { return }
                    item.duration = limit - item.start
                    project.updateImageOverlay(item)
                case .text(let id):
                    guard var item = project.textOverlays.first(where: { $0.id == id }) else { return }
                    item.duration = limit - item.start
                    project.updateTextOverlay(item)
                case .transition: break
                }
            }
        }
    }

    // MARK: Properties

    func updateOverlay(_ overlay: VideoOverlay, coalesce: Bool = false) {
        edit("Edit clip", coalesce: coalesce) { $0.updateVideoOverlay(overlay) }
    }

    func updateImage(_ overlay: VideoImageOverlay, coalesce: Bool = false) {
        edit("Edit image", coalesce: coalesce) { $0.updateImageOverlay(overlay) }
    }

    func updateText(_ overlay: VideoTextOverlay, coalesce: Bool = false) {
        edit("Edit text", coalesce: coalesce) { $0.updateTextOverlay(overlay) }
    }

    func updateSegment(_ segment: VideoSegment, coalesce: Bool = false) {
        edit("Edit clip", coalesce: coalesce) { $0.updateVideoSegment(segment) }
    }

    func updateAudio(_ segment: VideoAudioSegment, coalesce: Bool = false) {
        edit("Edit audio", coalesce: coalesce) { $0.updateAudioSegment(segment) }
    }

    func applyCropShape(_ shape: VideoOverlayShape, overlayID: UUID) {
        edit("Crop shape") { project in
            guard let overlay = project.videoOverlays.first(where: { $0.id == overlayID }) else { return }
            project.updateVideoOverlay(VideoCropPresets.apply(shape, to: overlay))
        }
    }

    /// Moves a visible video, image, or text by a canvas drag. The change is applied when the drag ends.
    func setBounds(_ bounds: VideoRect, for selection: VideoSelection) {
        edit("Move or resize") { project in
            switch selection {
            case .overlay(let id):
                guard var item = project.videoOverlays.first(where: { $0.id == id }) else { return }
                item.bounds = bounds
                project.updateVideoOverlay(item)
            case .image(let id):
                guard var item = project.imageOverlays.first(where: { $0.id == id }) else { return }
                item.bounds = bounds
                project.updateImageOverlay(item)
            case .text(let id):
                guard var item = project.textOverlays.first(where: { $0.id == id }) else { return }
                item.bounds = bounds
                project.updateTextOverlay(item)
            default: break
            }
        }
    }
}
