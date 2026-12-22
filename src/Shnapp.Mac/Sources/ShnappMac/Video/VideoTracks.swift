import Foundation

/// Track identity and order. Port of Core's `VideoProjectTracks`.
/// A track is a visual layer (identified by its layer id, or the base lane for `UUID.coreEmpty`) or an audio asset.
enum VideoTracks {
    static func layer(_ item: VideoOverlay) -> UUID {
        item.layerId == .coreEmpty ? item.id : item.layerId
    }

    static func layer(_ item: VideoImageOverlay) -> UUID {
        item.layerId == .coreEmpty ? item.id : item.layerId
    }

    static func layer(_ item: VideoTextOverlay) -> UUID {
        item.layerId == .coreEmpty ? item.id : item.layerId
    }

    /// Visual tracks appear above the recording (text, then images, then video); audio follows it.
    static func defaultOrder(_ project: VideoProject) -> [UUID] {
        var order: [UUID] = []
        order += orderedLayers(project.textOverlays, key: { VideoTracks.layer($0) }, zIndex: \.zIndex)
        order += orderedLayers(project.imageOverlays, key: { VideoTracks.layer($0) }, zIndex: \.zIndex)
        order += orderedLayers(project.videoOverlays, key: { VideoTracks.layer($0) }, zIndex: \.zIndex)
        order.append(.coreEmpty)
        let usedAudio = Set(project.audioSegments.map(\.assetId))
        let audioAssets = project.assets.filter { usedAudio.contains($0.id) }
        let sortedAudio = audioAssets.enumerated().sorted { left, right in
            let leftRank = audioRank(left.element.kind), rightRank = audioRank(right.element.kind)
            return leftRank != rightRank ? leftRank < rightRank : left.offset < right.offset
        }
        order += sortedAudio.map(\.element.id)
        return order
    }

    /// Saved order reconciled with tracks added after it was saved.
    static func orderedIDs(_ project: VideoProject) -> [UUID] {
        let fallback = defaultOrder(project)
        if project.trackOrder.isEmpty { return fallback }
        let present = Set(fallback)
        var order = uniqued(project.trackOrder.filter(present.contains))
        var included = Set(order)
        let audioIDs = Set(project.audioSegments.map(\.assetId))
        var newVisual: [UUID] = []
        var newAudio: [UUID] = []
        for id in fallback {
            if !included.insert(id).inserted { continue }
            if audioIDs.contains(id) { newAudio.append(id) } else { newVisual.append(id) }
        }
        newVisual.reverse()
        order = newVisual + order + newAudio
        return order
    }

    static func isAudio(_ project: VideoProject, _ id: UUID) -> Bool {
        id != .coreEmpty && project.audioSegments.contains { $0.assetId == id }
    }

    static func isVisual(_ project: VideoProject, _ id: UUID) -> Bool {
        id == .coreEmpty
            || project.videoOverlays.contains { layer($0) == id }
            || project.imageOverlays.contains { layer($0) == id }
            || project.textOverlays.contains { layer($0) == id }
    }

    static func contains(_ project: VideoProject, _ id: UUID) -> Bool {
        isVisual(project, id) || isAudio(project, id)
    }

    /// Visual track ids from top to bottom, including the base recording lane.
    static func visualRows(_ project: VideoProject) -> [UUID] {
        orderedIDs(project).filter { isVisual(project, $0) }
    }

    static func audioRows(_ project: VideoProject) -> [UUID] {
        orderedIDs(project).filter { isAudio(project, $0) }
    }

    static func uniqued(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// Groups items by layer. The top group has the highest z-index, and ties go to the one added last.
    static func orderedLayers<T>(_ items: [T], key: (T) -> UUID, zIndex: KeyPath<T, Int>) -> [UUID] {
        var groups: [UUID: (z: Int, maxIndex: Int)] = [:]
        var keys: [UUID] = []
        for (index, item) in items.enumerated() {
            let id = key(item)
            if let group = groups[id] {
                groups[id] = (group.z, index)
            } else {
                groups[id] = (items[index][keyPath: zIndex], index)
                keys.append(id)
            }
        }
        return keys.sorted { left, right in
            let l = groups[left]!, r = groups[right]!
            return l.z != r.z ? l.z > r.z : l.maxIndex > r.maxIndex
        }
    }

    private static func audioRank(_ kind: VideoAssetKind) -> Int {
        switch kind {
        case .computerAudio: 0
        case .microphoneAudio: 1
        default: 2
        }
    }
}

extension VideoProject {
    /// Sort orders that match Core's `Sort` helpers. Ids break ties, so the order is total.
    static func sortedSegments(_ items: [VideoSegment]) -> [VideoSegment] {
        items.sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
    }

    static func sortedAudio(_ items: [VideoAudioSegment]) -> [VideoAudioSegment] {
        items.sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
    }

    static func sortedOverlays(_ items: [VideoOverlay]) -> [VideoOverlay] {
        items.sorted { ($0.zIndex, $0.start, $0.id.uuidString) < ($1.zIndex, $1.start, $1.id.uuidString) }
    }
}
