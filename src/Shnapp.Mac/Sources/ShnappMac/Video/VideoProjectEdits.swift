import Foundation

/// A rule that Core would reject, or an operation whose target no longer exists.
struct VideoEditError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

/// Edits on a project snapshot. Each method mirrors one operation in Core's `VideoProjectEditor`.
/// Methods that return `Bool` return `false` when the target is missing or nothing would change, as Core does.
extension VideoProject {
    // MARK: Commit rules

    /// Drops hidden layers, transitions, and track state that no longer name existing items. Core's `Commit` does the same.
    mutating func pruneAfterEdit() {
        var present: Set<UUID> = [.coreEmpty]
        videoOverlays.forEach { present.insert(VideoTracks.layer($0)) }
        imageOverlays.forEach { present.insert(VideoTracks.layer($0)) }
        textOverlays.forEach { present.insert(VideoTracks.layer($0)) }
        hiddenLayerIds = VideoTracks.uniqued(hiddenLayerIds.filter(present.contains))

        transitions = prunedTransitions()

        let known = Set(VideoTracks.defaultOrder(self))
        trackOrder = VideoTracks.uniqued(trackOrder.filter(known.contains))
        lockedTrackIds = VideoTracks.uniqued(lockedTrackIds.filter(known.contains))
    }

    /// True when an edit changed a track that is locked in `before`. Core's `EnsureLockedTracksUnchanged`.
    func changesLockedTrack(comparedTo before: VideoProject) -> Bool {
        for id in before.lockedTrackIds {
            var changed: Bool
            if id == .coreEmpty {
                changed = before.videoSegments != videoSegments
            } else if VideoTracks.isAudio(before, id) {
                changed = before.audioSegments.filter { $0.assetId == id }.map { muteless($0) }
                    != audioSegments.filter { $0.assetId == id }.map { muteless($0) }
            } else {
                changed = before.videoOverlays.filter { VideoTracks.layer($0) == id }
                    != videoOverlays.filter { VideoTracks.layer($0) == id }
                    || before.imageOverlays.filter { VideoTracks.layer($0) == id }
                    != imageOverlays.filter { VideoTracks.layer($0) == id }
                    || before.textOverlays.filter { VideoTracks.layer($0) == id }
                    != textOverlays.filter { VideoTracks.layer($0) == id }
            }
            if !changed {
                changed = before.transitions.filter { belongs($0, to: id, in: before) }
                    != transitions.filter { belongs($0, to: id, in: self) }
            }
            if changed { return true }
        }
        return false
    }

    private func muteless(_ segment: VideoAudioSegment) -> VideoAudioSegment {
        var copy = segment
        copy.muted = false
        return copy
    }

    private func belongs(_ transition: VideoTransition, to trackID: UUID, in project: VideoProject) -> Bool {
        switch transition.lane {
        case .video:
            return trackID == .coreEmpty
        case .videoOverlay:
            return project.videoOverlays.contains { $0.id == transition.outgoingId && VideoTracks.layer($0) == trackID }
        case .image:
            return project.imageOverlays.contains { $0.id == transition.outgoingId && VideoTracks.layer($0) == trackID }
        case .text:
            return project.textOverlays.contains { $0.id == transition.outgoingId && VideoTracks.layer($0) == trackID }
        }
    }

    private func prunedTransitions() -> [VideoTransition] {
        var kept: [VideoTransition] = []
        var outgoing = Set<String>()
        var incoming = Set<String>()
        var occupied: [UUID: VideoTime] = [:]
        for item in transitions {
            guard let span = VideoTransitionGeometry.span(of: item, in: self) else { continue }
            let outKey = "\(item.lane.rawValue):\(item.outgoingId)"
            let inKey = "\(item.lane.rawValue):\(item.incomingId)"
            if outgoing.contains(outKey) || incoming.contains(inKey) { continue }
            let outgoingHalf = span.outgoingHalf
            let incomingHalf = span.incomingHalf
            let outgoingDuration = itemDuration(item.lane, item.outgoingId)
            let incomingDuration = itemDuration(item.lane, item.incomingId)
            if occupied[item.outgoingId, default: .zero] + outgoingHalf > outgoingDuration
                || occupied[item.incomingId, default: .zero] + incomingHalf > incomingDuration { continue }
            occupied[item.outgoingId] = occupied[item.outgoingId, default: .zero] + outgoingHalf
            occupied[item.incomingId] = occupied[item.incomingId, default: .zero] + incomingHalf
            outgoing.insert(outKey)
            incoming.insert(inKey)
            kept.append(item)
        }
        return kept
    }

    func itemDuration(_ lane: VideoTransitionLane, _ id: UUID) -> VideoTime {
        switch lane {
        case .video: videoSegments.first { $0.id == id }?.duration ?? .zero
        case .videoOverlay: videoOverlays.first { $0.id == id }?.duration ?? .zero
        case .image: imageOverlays.first { $0.id == id }?.duration ?? .zero
        case .text: textOverlays.first { $0.id == id }?.duration ?? .zero
        }
    }

    // MARK: Project and assets

    mutating func rename(_ newTitle: String) throws {
        title = try VideoTitle.normalize(newTitle)
    }

    mutating func addAsset(_ asset: VideoAsset) throws {
        guard [.importedVideo, .importedAudio, .image].contains(asset.kind) else {
            throw VideoEditError("Only imported video, audio, and image assets can be added after recording.")
        }
        assets.append(asset)
    }

    // MARK: Video overlay layers

    /// Adds an imported video on its own layer at `start`, plus optional stems. Nothing else moves.
    mutating func addVideoOverlay(asset: VideoAsset, at start: VideoTime, bounds: VideoRect,
                                  audioStems: [(asset: VideoAsset, segment: VideoAudioSegment)] = []) throws -> UUID {
        guard asset.kind == .importedVideo else {
            throw VideoEditError("The overlay asset must be an imported video.")
        }
        var overlay = VideoOverlay(id: UUID(), assetId: asset.id, start: start, sourceIn: .zero,
                                   sourceOut: asset.duration, bounds: bounds)
        overlay.layerId = overlay.id
        assets.append(asset)
        for stem in audioStems {
            guard stem.asset.kind == .importedAudio, stem.segment.assetId == stem.asset.id,
                  stem.segment.start >= .zero, stem.segment.end <= asset.duration else {
                throw VideoEditError("Audio stems must fit the imported video.")
            }
            assets.append(stem.asset)
            var segment = stem.segment
            segment.start = start + stem.segment.start
            audioSegments.append(segment)
        }
        videoOverlays.append(overlay)
        audioSegments = VideoProject.sortedAudio(audioSegments)
        videoOverlays = VideoProject.sortedOverlays(videoOverlays)
        return overlay.id
    }

    /// Adds a clip of an existing video asset on its own new layer.
    mutating func addVideoOverlayClip(assetId: UUID, start: VideoTime, sourceIn: VideoTime, sourceOut: VideoTime,
                                      bounds: VideoRect, zIndex: Int = 0) -> UUID {
        var overlay = VideoOverlay(id: UUID(), assetId: assetId, start: start, sourceIn: sourceIn,
                                   sourceOut: sourceOut, bounds: bounds, zIndex: zIndex)
        overlay.layerId = overlay.id
        videoOverlays.append(overlay)
        return overlay.id
    }

    @discardableResult
    mutating func updateVideoOverlay(_ overlay: VideoOverlay) -> Bool {
        guard let index = videoOverlays.firstIndex(where: { $0.id == overlay.id }) else { return false }
        var next = overlay
        next.layerId = VideoTracks.layer(overlay)
        if videoOverlays[index] == next { return false }
        videoOverlays[index] = next
        videoOverlays = VideoProject.sortedOverlays(videoOverlays)
        return true
    }

    @discardableResult
    mutating func moveVideoOverlay(_ id: UUID, start: VideoTime) -> Bool {
        guard let item = videoOverlays.first(where: { $0.id == id }) else { return false }
        var next = item
        next.start = start
        return updateVideoOverlay(next)
    }

    @discardableResult
    mutating func trimVideoOverlay(_ id: UUID, sourceIn: VideoTime, sourceOut: VideoTime) -> Bool {
        guard let item = videoOverlays.first(where: { $0.id == id }) else { return false }
        var next = item
        next.sourceIn = sourceIn
        next.sourceOut = sourceOut
        return updateVideoOverlay(next)
    }

    mutating func splitVideoOverlay(_ id: UUID, at time: VideoTime) throws -> UUID {
        guard let index = videoOverlays.firstIndex(where: { $0.id == id }) else {
            throw VideoEditError("Video overlay was not found.")
        }
        let original = videoOverlays[index]
        guard time > original.start, time < original.end else {
            throw VideoEditError("Split time must be inside the clip.")
        }
        var left = original
        left.sourceOut = original.sourceIn + (time - original.start)
        left.layerId = VideoTracks.layer(original)
        var right = original
        right.id = UUID()
        right.start = time
        right.sourceIn = left.sourceOut
        right.layerId = VideoTracks.layer(original)
        videoOverlays[index] = left
        videoOverlays.append(right)
        videoOverlays = VideoProject.sortedOverlays(videoOverlays)
        return right.id
    }

    @discardableResult
    mutating func deleteVideoOverlay(_ id: UUID) -> Bool {
        guard let index = videoOverlays.firstIndex(where: { $0.id == id }) else { return false }
        videoOverlays.remove(at: index)
        return true
    }

    /// Moves a whole layer one step up (`direction` 1) or down (`-1`) in the visual stack.
    @discardableResult
    mutating func moveVideoOverlayLayer(_ id: UUID, direction: Int) -> Bool {
        guard direction == 1 || direction == -1,
              let selected = videoOverlays.first(where: { $0.id == id }) else { return false }
        let layers = stackedLayers(videoOverlays, key: { VideoTracks.layer($0) }, zIndex: { $0.zIndex })
        let selectedKey = VideoTracks.layer(selected)
        guard let selectedIndex = layers.firstIndex(where: { $0.key == selectedKey }) else { return false }
        let nextIndex = selectedIndex + direction
        guard nextIndex >= 0, nextIndex < layers.count else { return false }
        var order: [UUID: Int] = [:]
        for (position, layer) in layers.enumerated() { order[layer.key] = position }
        order[layers[selectedIndex].key] = nextIndex
        order[layers[nextIndex].key] = selectedIndex
        videoOverlays = VideoProject.sortedOverlays(videoOverlays.map { item in
            var copy = item
            copy.zIndex = order[VideoTracks.layer(item)] ?? item.zIndex
            return copy
        })
        return true
    }

    /// Removes a marked range from one video overlay. Returns the surviving right-hand piece, or nil if the clip is gone.
    mutating func cutVideoOverlayRange(_ id: UUID, start: VideoTime, end: VideoTime) throws -> UUID? {
        guard let index = videoOverlays.firstIndex(where: { $0.id == id }) else {
            throw VideoEditError("Video overlay was not found.")
        }
        let item = videoOverlays[index]
        guard start >= .zero, end > start, end <= duration, start < item.end, end > item.start else {
            throw VideoEditError("Cut range must overlap the clip inside the project timeline.")
        }
        let cutStart = max(start, item.start)
        let cutEnd = min(end, item.end)
        var selected: UUID? = id
        if cutStart == item.start && cutEnd == item.end {
            videoOverlays.remove(at: index)
            selected = nil
        } else if cutStart == item.start {
            var next = item
            next.start = cutEnd
            next.sourceIn = item.sourceIn + (cutEnd - item.start)
            next.layerId = VideoTracks.layer(item)
            videoOverlays[index] = next
        } else {
            var left = item
            left.sourceOut = item.sourceIn + (cutStart - item.start)
            left.layerId = VideoTracks.layer(item)
            videoOverlays[index] = left
            if cutEnd < item.end {
                var right = item
                right.id = UUID()
                right.start = cutEnd
                right.sourceIn = item.sourceIn + (cutEnd - item.start)
                right.layerId = VideoTracks.layer(item)
                videoOverlays.insert(right, at: index + 1)
                selected = right.id
            }
        }
        videoOverlays = VideoProject.sortedOverlays(videoOverlays)
        return selected
    }

    // MARK: Tracks

    /// Shows or hides a visual track. `UUID.coreEmpty` is the base recording lane.
    @discardableResult
    mutating func setLayerVisible(_ layer: UUID, visible: Bool) -> Bool {
        if layer != .coreEmpty && !VideoTracks.isVisual(self, layer) { return false }
        let hidden = hiddenLayerIds.contains(layer)
        if hidden == !visible { return false }
        if visible {
            hiddenLayerIds.removeAll { $0 == layer }
        } else {
            hiddenLayerIds.append(layer)
        }
        return true
    }

    @discardableResult
    mutating func setTrackLocked(_ id: UUID, locked: Bool) -> Bool {
        guard VideoTracks.contains(self, id) else { return false }
        let wasLocked = lockedTrackIds.contains(id)
        if wasLocked == locked { return false }
        if locked {
            lockedTrackIds.append(id)
        } else {
            lockedTrackIds.removeAll { $0 == id }
        }
        return true
    }

    /// Moves an unlocked track beside another track in the same (visual or audio) section.
    @discardableResult
    mutating func moveTrack(_ id: UUID, target targetID: UUID, after: Bool) -> Bool {
        guard id != .coreEmpty, id != targetID, !lockedTrackIds.contains(id),
              VideoTracks.contains(self, id), VideoTracks.contains(self, targetID),
              VideoTracks.isAudio(self, id) == VideoTracks.isAudio(self, targetID) else { return false }
        let place = targetID == .coreEmpty ? false : after
        let current = VideoTracks.orderedIDs(self)
        var order = current
        let from = order.firstIndex(of: id) ?? 0
        order.remove(at: from)
        let target = order.firstIndex(of: targetID) ?? 0
        order.insert(id, at: target + (place ? 1 : 0))
        if order == current { return false }
        trackOrder = order
        return true
    }

    private func stackedLayers<T>(_ items: [T], key: (T) -> UUID, zIndex: (T) -> Int) -> [(key: UUID, first: Int, minIndex: Int)] {
        var groups: [UUID: (z: Int, minIndex: Int)] = [:]
        var keys: [UUID] = []
        for (index, item) in items.enumerated() {
            let id = key(item)
            if groups[id] == nil {
                groups[id] = (zIndex(item), index)
                keys.append(id)
            }
        }
        let layers = keys.map { (key: $0, first: groups[$0]!.z, minIndex: groups[$0]!.minIndex) }
        return layers.sorted { $0.first != $1.first ? $0.first < $1.first : $0.minIndex < $1.minIndex }
    }

    // MARK: Ripple insert

    /// Inserts a new imported video at `at`, pushing later clips on every lane right by its duration.
    @discardableResult
    mutating func insertVideoAsset(_ asset: VideoAsset, at time: VideoTime,
                                   audioStems: [(asset: VideoAsset, segment: VideoAudioSegment)] = []) throws -> UUID {
        guard asset.kind == .importedVideo else {
            throw VideoEditError("The inserted asset must be an imported video.")
        }
        return try insertVideo(asset, at: time, addAsset: true, audioStems: audioStems)
    }

    @discardableResult
    mutating func insertVideoClip(assetId: UUID, at time: VideoTime) throws -> UUID {
        guard let asset = assets.first(where: { $0.id == assetId }) else {
            throw VideoEditError("Video asset was not found.")
        }
        guard asset.kind == .importedVideo else {
            throw VideoEditError("The inserted asset must be an imported video.")
        }
        return try insertVideo(asset, at: time, addAsset: false, audioStems: [])
    }

    private mutating func insertVideo(_ asset: VideoAsset, at time: VideoTime, addAsset: Bool,
                                      audioStems: [(asset: VideoAsset, segment: VideoAudioSegment)]) throws -> UUID {
        guard time >= .zero, time <= duration else {
            throw VideoEditError("Insert time must be on the video timeline.")
        }
        guard asset.duration > .zero else {
            throw VideoEditError("The imported video must have a duration.")
        }
        for stem in audioStems {
            guard stem.asset.kind == .importedAudio, stem.segment.assetId == stem.asset.id,
                  stem.segment.start >= .zero, stem.segment.end <= asset.duration else {
                throw VideoEditError("Audio stems must be imported audio within the inserted video's duration.")
            }
        }
        let shift = asset.duration
        let inserted = VideoSegment(id: UUID(), assetId: asset.id, start: time, sourceIn: .zero,
                                    sourceOut: asset.duration)

        var video: [VideoSegment] = []
        for segment in videoSegments {
            if segment.end <= time { video.append(segment); continue }
            if segment.start >= time {
                var moved = segment
                moved.start = segment.start + shift
                video.append(moved)
                continue
            }
            let leftDuration = time - segment.start
            var left = segment
            left.sourceOut = segment.sourceIn + leftDuration
            left.fadeIn = min(segment.fadeIn, leftDuration)
            left.fadeOut = .zero
            var right = segment
            right.id = UUID()
            right.start = time + shift
            right.sourceIn = segment.sourceIn + leftDuration
            right.fadeIn = .zero
            right.fadeOut = min(segment.fadeOut, segment.end - time)
            video += [left, right]
        }
        video.append(inserted)

        var audio: [VideoAudioSegment] = []
        for segment in audioSegments {
            if segment.end <= time { audio.append(segment); continue }
            if segment.start >= time {
                var moved = segment
                moved.start = segment.start + shift
                audio.append(moved)
                continue
            }
            let leftDuration = time - segment.start
            var left = segment
            left.sourceOut = segment.sourceIn + leftDuration
            var right = segment
            right.id = UUID()
            right.start = time + shift
            right.sourceIn = segment.sourceIn + leftDuration
            audio += [left, right]
        }
        for stem in audioStems {
            var segment = stem.segment
            segment.start = time + stem.segment.start
            audio.append(segment)
        }

        var images: [VideoImageOverlay] = []
        for overlay in imageOverlays {
            if overlay.end <= time { images.append(overlay); continue }
            if overlay.start >= time {
                var moved = overlay
                moved.start = overlay.start + shift
                images.append(moved)
                continue
            }
            var left = overlay
            left.duration = time - overlay.start
            left.layerId = VideoTracks.layer(overlay)
            var right = overlay
            right.id = UUID()
            right.start = time + shift
            right.duration = overlay.end - time
            right.layerId = VideoTracks.layer(overlay)
            images += [left, right]
        }

        var texts: [VideoTextOverlay] = []
        for overlay in textOverlays {
            if overlay.end <= time { texts.append(overlay); continue }
            if overlay.start >= time {
                var moved = overlay
                moved.start = overlay.start + shift
                texts.append(moved)
                continue
            }
            var left = overlay
            left.duration = time - overlay.start
            left.layerId = VideoTracks.layer(overlay)
            var right = overlay
            right.id = UUID()
            right.start = time + shift
            right.duration = overlay.end - time
            right.layerId = VideoTracks.layer(overlay)
            texts += [left, right]
        }

        if addAsset {
            assets.append(asset)
            assets += audioStems.map(\.asset)
        }
        videoSegments = VideoProject.sortedSegments(video)
        audioSegments = VideoProject.sortedAudio(audio)
        imageOverlays = images
        textOverlays = texts
        videoOverlays = rippleInsertVideoOverlays(videoOverlays, at: time, duration: shift)
        return inserted.id
    }

    private func rippleInsertVideoOverlays(_ items: [VideoOverlay], at time: VideoTime, duration: VideoTime) -> [VideoOverlay] {
        var result: [VideoOverlay] = []
        for item in items {
            if item.end <= time { result.append(item); continue }
            if item.start >= time {
                var moved = item
                moved.start = item.start + duration
                result.append(moved)
                continue
            }
            let left = time - item.start
            var leftPiece = item
            leftPiece.sourceOut = item.sourceIn + left
            leftPiece.layerId = VideoTracks.layer(item)
            var rightPiece = item
            rightPiece.id = UUID()
            rightPiece.start = time + duration
            rightPiece.sourceIn = item.sourceIn + left
            rightPiece.layerId = VideoTracks.layer(item)
            result += [leftPiece, rightPiece]
        }
        return VideoProject.sortedOverlays(result)
    }

    // MARK: Base video lane

    mutating func addVideoSegment(_ segment: VideoSegment) {
        videoSegments = VideoProject.sortedSegments(videoSegments + [segment])
    }

    mutating func addAudioSegment(_ segment: VideoAudioSegment) {
        audioSegments = VideoProject.sortedAudio(audioSegments + [segment])
    }

    mutating func addImageOverlay(_ overlay: VideoImageOverlay) {
        var item = overlay
        item.layerId = VideoTracks.layer(overlay)
        imageOverlays.append(item)
    }

    mutating func addTextOverlay(_ overlay: VideoTextOverlay) {
        var item = overlay
        item.layerId = VideoTracks.layer(overlay)
        textOverlays.append(item)
    }

    @discardableResult
    mutating func updateVideoSegment(_ segment: VideoSegment) -> Bool {
        guard let index = videoSegments.firstIndex(where: { $0.id == segment.id }) else { return false }
        var fitted = segment
        let fadeIn = min(segment.fadeIn, segment.duration)
        fitted.fadeIn = fadeIn
        fitted.fadeOut = min(segment.fadeOut, segment.duration - fadeIn)
        if videoSegments[index] == fitted { return false }
        videoSegments[index] = fitted
        videoSegments = VideoProject.sortedSegments(videoSegments)
        return true
    }

    @discardableResult
    mutating func setVideoFades(_ id: UUID, fadeIn: VideoTime, fadeOut: VideoTime) -> Bool {
        guard let index = videoSegments.firstIndex(where: { $0.id == id }) else { return false }
        if videoSegments[index].fadeIn == fadeIn && videoSegments[index].fadeOut == fadeOut { return false }
        videoSegments[index].fadeIn = fadeIn
        videoSegments[index].fadeOut = fadeOut
        return true
    }

    /// Dip to black at a cut between touching base clips, one undoable edit. Replaces both sides' fades.
    @discardableResult
    mutating func applyDipToBlackAtCut(_ outgoingID: UUID, durationPerSide: VideoTime) throws -> Bool {
        guard durationPerSide > .zero, durationPerSide <= VideoTime(seconds: 5) else {
            throw VideoEditError("Dip duration must be between a frame and five seconds.")
        }
        guard let outgoing = videoSegments.first(where: { $0.id == outgoingID }),
              let incoming = videoSegments.first(where: { $0.start == outgoing.end && $0.id != outgoing.id })
        else { return false }
        let half = min(durationPerSide, min(outgoing.duration - outgoing.fadeIn, incoming.duration - incoming.fadeOut))
        if half <= .zero || transitions.contains(where: {
            $0.lane == .video && $0.outgoingId == outgoing.id && $0.incomingId == incoming.id
        }) { return false }
        try addTransition(lane: .video, outgoingID: outgoing.id, incomingID: incoming.id,
                          effect: .dipToBlack, duration: VideoTime(ticks: half.ticks * 2))
        return true
    }

    @discardableResult
    mutating func addTransition(lane: VideoTransitionLane, outgoingID: UUID, incomingID: UUID,
                                effect: VideoTransitionEffect, duration: VideoTime) throws -> UUID {
        let transition = VideoTransition(id: UUID(), lane: lane, outgoingId: outgoingID,
                                         incomingId: incomingID, effect: effect, duration: duration)
        transitions.append(transition)
        if lane == .video,
           let outIndex = videoSegments.firstIndex(where: { $0.id == outgoingID }),
           let inIndex = videoSegments.firstIndex(where: { $0.id == incomingID }) {
            videoSegments[outIndex].fadeOut = .zero
            videoSegments[inIndex].fadeIn = .zero
        }
        guard VideoTransitionGeometry.span(of: transition, in: self) != nil else {
            throw VideoEditError("A transition must fit two touching clips on one lane.")
        }
        return transition.id
    }

    @discardableResult
    mutating func updateTransition(_ transition: VideoTransition) throws -> Bool {
        guard let index = transitions.firstIndex(where: { $0.id == transition.id }),
              transitions[index] != transition else { return false }
        transitions[index] = transition
        guard VideoTransitionGeometry.span(of: transition, in: self) != nil else {
            throw VideoEditError("A transition must fit two touching clips on one lane.")
        }
        return true
    }

    @discardableResult
    mutating func deleteTransition(_ id: UUID) -> Bool {
        guard let index = transitions.firstIndex(where: { $0.id == id }) else { return false }
        transitions.remove(at: index)
        return true
    }

    @discardableResult
    mutating func trimVideoSegment(_ id: UUID, sourceIn: VideoTime, sourceOut: VideoTime) -> Bool {
        guard var segment = videoSegments.first(where: { $0.id == id }) else { return false }
        segment.sourceIn = sourceIn
        segment.sourceOut = sourceOut
        return updateVideoSegment(segment)
    }

    @discardableResult
    mutating func moveVideoSegment(_ id: UUID, start: VideoTime) -> Bool {
        guard var segment = videoSegments.first(where: { $0.id == id }) else { return false }
        segment.start = start
        return updateVideoSegment(segment)
    }

    mutating func splitVideoSegment(_ id: UUID, at time: VideoTime) throws -> UUID {
        guard let index = videoSegments.firstIndex(where: { $0.id == id }) else {
            throw VideoEditError("Video segment was not found.")
        }
        let original = videoSegments[index]
        guard time > original.start, time < original.end else {
            throw VideoEditError("Split time must be inside the segment.")
        }
        let leftDuration = time - original.start
        var left = original
        left.sourceOut = original.sourceIn + leftDuration
        left.fadeIn = min(original.fadeIn, leftDuration)
        left.fadeOut = .zero
        var right = original
        right.id = UUID()
        right.start = time
        right.sourceIn = left.sourceOut
        right.fadeIn = .zero
        right.fadeOut = min(original.fadeOut, original.end - time)
        videoSegments[index] = left
        videoSegments.append(right)
        videoSegments = VideoProject.sortedSegments(videoSegments)
        return right.id
    }

    /// Deletes a base clip. With `ripple`, the gap closes across every lane.
    @discardableResult
    mutating func deleteVideoSegment(_ id: UUID, ripple: Bool = false) throws -> Bool {
        guard let index = videoSegments.firstIndex(where: { $0.id == id }) else { return false }
        let segment = videoSegments[index]
        if ripple {
            try cutRange(start: segment.start, end: segment.end)
            return true
        }
        videoSegments.remove(at: index)
        if videoSegments.isEmpty {
            throw VideoEditError("A video project must retain a primary video segment.")
        }
        return true
    }

    // MARK: Audio

    @discardableResult
    mutating func updateAudioSegment(_ segment: VideoAudioSegment) -> Bool {
        guard let index = audioSegments.firstIndex(where: { $0.id == segment.id }),
              audioSegments[index] != segment else { return false }
        audioSegments[index] = segment
        audioSegments = VideoProject.sortedAudio(audioSegments)
        return true
    }

    @discardableResult
    mutating func trimAudioSegment(_ id: UUID, sourceIn: VideoTime, sourceOut: VideoTime) -> Bool {
        guard var segment = audioSegments.first(where: { $0.id == id }) else { return false }
        segment.sourceIn = sourceIn
        segment.sourceOut = sourceOut
        return updateAudioSegment(segment)
    }

    @discardableResult
    mutating func moveAudioSegment(_ id: UUID, start: VideoTime) -> Bool {
        guard var segment = audioSegments.first(where: { $0.id == id }) else { return false }
        segment.start = start
        return updateAudioSegment(segment)
    }

    @discardableResult
    mutating func setAudioGain(_ id: UUID, gain: Double) -> Bool {
        guard var segment = audioSegments.first(where: { $0.id == id }) else { return false }
        segment.gain = gain
        return updateAudioSegment(segment)
    }

    @discardableResult
    mutating func setAudioMuted(_ id: UUID, muted: Bool) -> Bool {
        guard var segment = audioSegments.first(where: { $0.id == id }) else { return false }
        segment.muted = muted
        return updateAudioSegment(segment)
    }

    /// Mutes or unmutes every piece of one audio asset.
    @discardableResult
    mutating func setAudioTrackMuted(assetID: UUID, muted: Bool) -> Bool {
        guard audioSegments.contains(where: { $0.assetId == assetID && $0.muted != muted }) else { return false }
        audioSegments = audioSegments.map { item in
            guard item.assetId == assetID else { return item }
            var copy = item
            copy.muted = muted
            return copy
        }
        return true
    }

    mutating func splitAudioSegment(_ id: UUID, at time: VideoTime) throws -> UUID {
        guard let index = audioSegments.firstIndex(where: { $0.id == id }) else {
            throw VideoEditError("Audio segment was not found.")
        }
        let original = audioSegments[index]
        guard time > original.start, time < original.end else {
            throw VideoEditError("Split time must be inside the segment.")
        }
        var left = original
        left.sourceOut = original.sourceIn + (time - original.start)
        var right = original
        right.id = UUID()
        right.start = time
        right.sourceIn = left.sourceOut
        audioSegments[index] = left
        audioSegments.append(right)
        audioSegments = VideoProject.sortedAudio(audioSegments)
        return right.id
    }

    @discardableResult
    mutating func deleteAudioSegment(_ id: UUID) -> Bool {
        guard let index = audioSegments.firstIndex(where: { $0.id == id }) else { return false }
        audioSegments.remove(at: index)
        return true
    }

    /// Silences a marked range of one audio clip. Video time and other tracks stay put.
    mutating func cutAudioRange(_ id: UUID, start: VideoTime, end: VideoTime) throws {
        guard let index = audioSegments.firstIndex(where: { $0.id == id }) else {
            throw VideoEditError("Audio segment was not found.")
        }
        let selected = audioSegments[index]
        guard start >= .zero, end > start, end <= duration, start < selected.end, end > selected.start else {
            throw VideoEditError("Cut range must overlap the selected audio clip inside the video timeline.")
        }
        let cutStart = max(start, selected.start)
        let cutEnd = min(end, selected.end)
        audioSegments.remove(at: index)
        if cutStart > selected.start {
            var left = selected
            left.sourceOut = selected.sourceIn + (cutStart - selected.start)
            audioSegments.append(left)
        }
        if cutEnd < selected.end {
            var right = selected
            right.id = cutStart > selected.start ? UUID() : selected.id
            right.start = cutEnd
            right.sourceIn = selected.sourceIn + (cutEnd - selected.start)
            audioSegments.append(right)
        }
        audioSegments = VideoProject.sortedAudio(audioSegments)
    }

    // MARK: Image overlays

    @discardableResult
    mutating func updateImageOverlay(_ overlay: VideoImageOverlay) -> Bool {
        guard let index = imageOverlays.firstIndex(where: { $0.id == overlay.id }),
              imageOverlays[index] != overlay else { return false }
        imageOverlays[index] = overlay
        return true
    }

    @discardableResult
    mutating func moveImageLayer(_ id: UUID, direction: Int) -> Bool {
        guard direction == 1 || direction == -1,
              let selected = imageOverlays.first(where: { $0.id == id }) else { return false }
        let layers = stackedLayers(imageOverlays, key: { VideoTracks.layer($0) }, zIndex: { $0.zIndex })
        let selectedKey = VideoTracks.layer(selected)
        guard let selectedIndex = layers.firstIndex(where: { $0.key == selectedKey }) else { return false }
        let nextIndex = selectedIndex + direction
        guard nextIndex >= 0, nextIndex < layers.count else { return false }
        var order: [UUID: Int] = [:]
        for (position, layer) in layers.enumerated() { order[layer.key] = position }
        order[layers[selectedIndex].key] = nextIndex
        order[layers[nextIndex].key] = selectedIndex
        imageOverlays = imageOverlays.map { item in
            var copy = item
            copy.zIndex = order[VideoTracks.layer(item)] ?? item.zIndex
            return copy
        }
        return true
    }

    @discardableResult
    mutating func deleteImageOverlay(_ id: UUID) -> Bool {
        guard let index = imageOverlays.firstIndex(where: { $0.id == id }) else { return false }
        imageOverlays.remove(at: index)
        return true
    }

    mutating func splitImageOverlay(_ id: UUID, at time: VideoTime) throws -> UUID {
        guard let index = imageOverlays.firstIndex(where: { $0.id == id }) else {
            throw VideoEditError("Image overlay was not found.")
        }
        let image = imageOverlays[index]
        guard time > image.start, time < image.end else {
            throw VideoEditError("Split time must be inside the selected image.")
        }
        var right = image
        right.id = UUID()
        right.start = time
        right.duration = image.end - time
        right.layerId = VideoTracks.layer(image)
        var left = image
        left.duration = time - image.start
        left.layerId = VideoTracks.layer(image)
        imageOverlays[index] = left
        imageOverlays.insert(right, at: index + 1)
        return right.id
    }

    mutating func cutImageRange(_ id: UUID, start: VideoTime, end: VideoTime) throws -> UUID? {
        guard let index = imageOverlays.firstIndex(where: { $0.id == id }) else {
            throw VideoEditError("Image overlay was not found.")
        }
        let image = imageOverlays[index]
        guard start >= .zero, end > start, end <= duration, start < image.end, end > image.start else {
            throw VideoEditError("Cut range must overlap the selected image inside the video timeline.")
        }
        let cutStart = max(start, image.start)
        let cutEnd = min(end, image.end)
        var selected: UUID? = id
        if cutStart == image.start && cutEnd == image.end {
            imageOverlays.remove(at: index)
            selected = nil
        } else if cutStart == image.start {
            var next = image
            next.start = cutEnd
            next.duration = image.end - cutEnd
            next.layerId = VideoTracks.layer(image)
            imageOverlays[index] = next
        } else {
            var left = image
            left.duration = cutStart - image.start
            left.layerId = VideoTracks.layer(image)
            imageOverlays[index] = left
            if cutEnd < image.end {
                var right = image
                right.id = UUID()
                right.start = cutEnd
                right.duration = image.end - cutEnd
                right.layerId = VideoTracks.layer(image)
                imageOverlays.insert(right, at: index + 1)
                selected = right.id
            }
        }
        return selected
    }

    // MARK: Text overlays

    @discardableResult
    mutating func updateTextOverlay(_ overlay: VideoTextOverlay) -> Bool {
        guard let index = textOverlays.firstIndex(where: { $0.id == overlay.id }),
              textOverlays[index] != overlay else { return false }
        textOverlays[index] = overlay
        return true
    }

    @discardableResult
    mutating func deleteTextOverlay(_ id: UUID) -> Bool {
        guard let index = textOverlays.firstIndex(where: { $0.id == id }) else { return false }
        textOverlays.remove(at: index)
        return true
    }

    mutating func splitTextOverlay(_ id: UUID, at time: VideoTime) throws -> UUID {
        guard let index = textOverlays.firstIndex(where: { $0.id == id }) else {
            throw VideoEditError("Text overlay was not found.")
        }
        let text = textOverlays[index]
        guard time > text.start, time < text.end else {
            throw VideoEditError("Split time must be inside the selected text.")
        }
        var right = text
        right.id = UUID()
        right.start = time
        right.duration = text.end - time
        right.layerId = VideoTracks.layer(text)
        var left = text
        left.duration = time - text.start
        left.layerId = VideoTracks.layer(text)
        textOverlays[index] = left
        textOverlays.insert(right, at: index + 1)
        return right.id
    }

    mutating func cutTextRange(_ id: UUID, start: VideoTime, end: VideoTime) throws -> UUID? {
        guard let index = textOverlays.firstIndex(where: { $0.id == id }) else {
            throw VideoEditError("Text overlay was not found.")
        }
        let text = textOverlays[index]
        guard start >= .zero, end > start, end <= duration, start < text.end, end > text.start else {
            throw VideoEditError("Cut range must overlap the selected text inside the video timeline.")
        }
        let cutStart = max(start, text.start)
        let cutEnd = min(end, text.end)
        var selected: UUID? = id
        if cutStart == text.start && cutEnd == text.end {
            textOverlays.remove(at: index)
            selected = nil
        } else if cutStart == text.start {
            var next = text
            next.start = cutEnd
            next.duration = text.end - cutEnd
            next.layerId = VideoTracks.layer(text)
            textOverlays[index] = next
        } else {
            var left = text
            left.duration = cutStart - text.start
            left.layerId = VideoTracks.layer(text)
            textOverlays[index] = left
            if cutEnd < text.end {
                var right = text
                right.id = UUID()
                right.start = cutEnd
                right.duration = text.end - cutEnd
                right.layerId = VideoTracks.layer(text)
                textOverlays.insert(right, at: index + 1)
                selected = right.id
            }
        }
        return selected
    }

    // MARK: Ripple cut

    /// Removes `[start, end)` from every lane and shifts later content left. Items crossing an edge are trimmed or split.
    mutating func cutRange(start: VideoTime, end: VideoTime) throws {
        guard start >= .zero, end > start, end <= duration else {
            throw VideoEditError("Cut range must be inside the video timeline.")
        }
        let video = cutVideo(start: start, end: end)
        if video.isEmpty {
            throw VideoEditError("A cut cannot remove every primary video segment.")
        }
        videoSegments = video
        audioSegments = cutAudio(start: start, end: end)
        imageOverlays = cutImages(start: start, end: end)
        textOverlays = cutTexts(start: start, end: end)
        videoOverlays = cutVideoOverlays(start: start, end: end)
    }

    private func cutVideo(start: VideoTime, end: VideoTime) -> [VideoSegment] {
        var result: [VideoSegment] = []
        for item in videoSegments {
            if item.end <= start { result.append(item); continue }
            if item.start >= end {
                var moved = item
                moved.start = item.start - (end - start)
                result.append(moved)
                continue
            }
            let left = start > item.start ? start - item.start : .zero
            let right = item.end > end ? item.end - end : .zero
            if left > .zero {
                var piece = item
                piece.sourceOut = item.sourceIn + left
                piece.fadeIn = min(item.fadeIn, left)
                piece.fadeOut = .zero
                result.append(piece)
            }
            if right > .zero {
                var piece = item
                piece.id = left > .zero ? UUID() : item.id
                piece.start = start
                piece.sourceIn = item.sourceOut - right
                piece.fadeIn = .zero
                piece.fadeOut = min(item.fadeOut, right)
                result.append(piece)
            }
        }
        return VideoProject.sortedSegments(result)
    }

    private func cutAudio(start: VideoTime, end: VideoTime) -> [VideoAudioSegment] {
        var result: [VideoAudioSegment] = []
        for item in audioSegments {
            if item.end <= start { result.append(item); continue }
            if item.start >= end {
                var moved = item
                moved.start = item.start - (end - start)
                result.append(moved)
                continue
            }
            let left = start > item.start ? start - item.start : .zero
            let right = item.end > end ? item.end - end : .zero
            if left > .zero {
                var piece = item
                piece.sourceOut = item.sourceIn + left
                result.append(piece)
            }
            if right > .zero {
                var piece = item
                piece.id = left > .zero ? UUID() : item.id
                piece.start = start
                piece.sourceIn = item.sourceOut - right
                result.append(piece)
            }
        }
        return VideoProject.sortedAudio(result)
    }

    private func cutVideoOverlays(start: VideoTime, end: VideoTime) -> [VideoOverlay] {
        var result: [VideoOverlay] = []
        for item in videoOverlays {
            if item.end <= start { result.append(item); continue }
            if item.start >= end {
                var moved = item
                moved.start = item.start - (end - start)
                result.append(moved)
                continue
            }
            let left = start > item.start ? start - item.start : .zero
            let right = item.end > end ? item.end - end : .zero
            if left > .zero {
                var piece = item
                piece.sourceOut = item.sourceIn + left
                piece.layerId = VideoTracks.layer(item)
                result.append(piece)
            }
            if right > .zero {
                var piece = item
                piece.id = left > .zero ? UUID() : item.id
                piece.start = start
                piece.sourceIn = item.sourceOut - right
                piece.layerId = VideoTracks.layer(item)
                result.append(piece)
            }
        }
        return VideoProject.sortedOverlays(result)
    }

    private func cutImages(start: VideoTime, end: VideoTime) -> [VideoImageOverlay] {
        var result: [VideoImageOverlay] = []
        for item in imageOverlays {
            if item.end <= start { result.append(item); continue }
            if item.start >= end {
                var moved = item
                moved.start = item.start - (end - start)
                result.append(moved)
                continue
            }
            let left = start > item.start ? start - item.start : .zero
            let right = item.end > end ? item.end - end : .zero
            if left > .zero {
                var piece = item
                piece.duration = left
                piece.layerId = VideoTracks.layer(item)
                result.append(piece)
            }
            if right > .zero {
                var piece = item
                piece.id = left > .zero ? UUID() : item.id
                piece.start = start
                piece.duration = right
                piece.layerId = left > .zero ? VideoTracks.layer(item) : item.layerId
                result.append(piece)
            }
        }
        return result
    }

    private func cutTexts(start: VideoTime, end: VideoTime) -> [VideoTextOverlay] {
        var result: [VideoTextOverlay] = []
        for item in textOverlays {
            if item.end <= start { result.append(item); continue }
            if item.start >= end {
                var moved = item
                moved.start = item.start - (end - start)
                result.append(moved)
                continue
            }
            let left = start > item.start ? start - item.start : .zero
            let right = item.end > end ? item.end - end : .zero
            if left > .zero {
                var piece = item
                piece.duration = left
                piece.layerId = VideoTracks.layer(item)
                result.append(piece)
            }
            if right > .zero {
                var piece = item
                piece.id = left > .zero ? UUID() : item.id
                piece.start = start
                piece.duration = right
                piece.layerId = VideoTracks.layer(item)
                result.append(piece)
            }
        }
        return result
    }
}

/// Title rules from Core's `ShnappTitles`: trim, then reject blank, overlong, or control-character titles.
enum VideoTitle {
    static let maximumLength = 120

    static func normalize(_ title: String) throws -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maximumLength,
              !trimmed.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { throw VideoEditError("Use a title of 1–120 characters without line breaks or control characters.") }
        return trimmed
    }
}
