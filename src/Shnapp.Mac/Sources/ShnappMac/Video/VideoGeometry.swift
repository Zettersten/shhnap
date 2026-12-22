import Foundation

/// Transition window around a cut in project time. Port of Core's `VideoTransitionSpan`.
struct VideoTransitionSpan: Equatable {
    var cut: VideoTime
    var start: VideoTime
    var end: VideoTime

    var outgoingHalf: VideoTime { cut - start }
    var incomingHalf: VideoTime { end - cut }
}

/// Visual state of both clips at one point in a transition. Offsets are fractions of each clip's bounds.
struct VideoTransitionSample: Equatable {
    var outgoingOpacity: Double
    var incomingOpacity: Double
    var outgoingOffsetX: Double
    var outgoingOffsetY: Double
    var incomingOffsetX: Double
    var incomingOffsetY: Double
    var outgoingScale: Double
    var incomingScale: Double
    var backdropColor: String?
}

/// Port of Core's `VideoTransitionGeometry`.
enum VideoTransitionGeometry {
    static func span(of transition: VideoTransition, in project: VideoProject) -> VideoTransitionSpan? {
        let duration = transition.duration
        let isDip = transition.effect == .dipToBlack || transition.effect == .dipToWhite
        if duration <= .zero || duration > VideoTime(seconds: 10)
            || (!isDip && duration > VideoTime(seconds: 2))
            || transition.outgoingId == transition.incomingId {
            return nil
        }

        var outgoingStart = VideoTime.zero, outgoingEnd = VideoTime.zero
        var incomingStart = VideoTime.zero, incomingEnd = VideoTime.zero
        var outgoingOppositeFade = VideoTime.zero
        var incomingOppositeFade = VideoTime.zero
        switch transition.lane {
        case .video:
            guard let outgoing = project.videoSegments.first(where: { $0.id == transition.outgoingId }),
                  let incoming = project.videoSegments.first(where: { $0.id == transition.incomingId }),
                  outgoing.fadeOut <= .zero, incoming.fadeIn <= .zero else { return nil }
            outgoingStart = outgoing.start
            outgoingEnd = outgoing.end
            incomingStart = incoming.start
            incomingEnd = incoming.end
            outgoingOppositeFade = outgoing.fadeIn
            incomingOppositeFade = incoming.fadeOut
        case .image:
            guard let outgoing = project.imageOverlays.first(where: { $0.id == transition.outgoingId }),
                  let incoming = project.imageOverlays.first(where: { $0.id == transition.incomingId }),
                  VideoTracks.layer(outgoing) == VideoTracks.layer(incoming) else { return nil }
            (outgoingStart, outgoingEnd, incomingStart, incomingEnd) = (outgoing.start, outgoing.end, incoming.start, incoming.end)
        case .videoOverlay:
            guard let outgoing = project.videoOverlays.first(where: { $0.id == transition.outgoingId }),
                  let incoming = project.videoOverlays.first(where: { $0.id == transition.incomingId }),
                  VideoTracks.layer(outgoing) == VideoTracks.layer(incoming) else { return nil }
            (outgoingStart, outgoingEnd, incomingStart, incomingEnd) = (outgoing.start, outgoing.end, incoming.start, incoming.end)
        case .text:
            guard let outgoing = project.textOverlays.first(where: { $0.id == transition.outgoingId }),
                  let incoming = project.textOverlays.first(where: { $0.id == transition.incomingId }),
                  VideoTracks.layer(outgoing) == VideoTracks.layer(incoming) else { return nil }
            (outgoingStart, outgoingEnd, incomingStart, incomingEnd) = (outgoing.start, outgoing.end, incoming.start, incoming.end)
        }

        let half = VideoTime(ticks: duration.ticks / 2)
        let incomingHalf = duration - half
        guard outgoingEnd == incomingStart,
              outgoingEnd - outgoingStart - outgoingOppositeFade >= half,
              incomingEnd - incomingStart - incomingOppositeFade >= incomingHalf else { return nil }
        return VideoTransitionSpan(cut: outgoingEnd, start: outgoingEnd - half, end: outgoingEnd + incomingHalf)
    }

    /// Progress is 0 at the span start and 1 at its end. Matches Core's `Sample`.
    static func sample(_ effect: VideoTransitionEffect, progress: Double) -> VideoTransitionSample {
        let p = progress.isFinite ? min(max(progress, 0), 1) : 0
        func plain(_ outgoing: Double, _ incoming: Double, _ ox: Double, _ oy: Double,
                   _ ix: Double, _ iy: Double, _ os: Double = 1, _ ins: Double = 1,
                   backdrop: String? = nil) -> VideoTransitionSample {
            VideoTransitionSample(outgoingOpacity: outgoing, incomingOpacity: incoming,
                                  outgoingOffsetX: ox, outgoingOffsetY: oy,
                                  incomingOffsetX: ix, incomingOffsetY: iy,
                                  outgoingScale: os, incomingScale: ins, backdropColor: backdrop)
        }
        switch effect {
        case .fade: return plain(1 - p, p, 0, 0, 0, 0)
        case .dipToBlack: return dip(p, "#000000")
        case .dipToWhite: return dip(p, "#FFFFFF")
        case .slideLeft: return plain(1, 1, -p, 0, 1 - p, 0)
        case .slideRight: return plain(1, 1, p, 0, p - 1, 0)
        case .slideUp: return plain(1, 1, 0, -p, 0, 1 - p)
        case .slideDown: return plain(1, 1, 0, p, 0, p - 1)
        case .zoomIn: return plain(1 - p, p, 0, 0, 0, 0, 1 + p * 0.25, 0.75 + p * 0.25)
        case .zoomOut: return plain(1 - p, p, 0, 0, 0, 0, 1 - p * 0.25, 1.25 - p * 0.25)
        }
    }

    private static func dip(_ p: Double, _ color: String) -> VideoTransitionSample {
        VideoTransitionSample(outgoingOpacity: max(0, 1 - 2 * p), incomingOpacity: max(0, 2 * p - 1),
                              outgoingOffsetX: 0, outgoingOffsetY: 0,
                              incomingOffsetX: 0, incomingOffsetY: 0,
                              outgoingScale: 1, incomingScale: 1, backdropColor: color)
    }
}

/// Port of Core's `VideoOverlayCropPresets`: applies a crop shape to a video or image layer.
enum VideoCropPresets {
    static func isSquare(_ shape: VideoOverlayShape) -> Bool {
        shape == .square || shape == .circle || shape == .squircle
    }

    static func apply(_ shape: VideoOverlayShape, to overlay: VideoOverlay) -> VideoOverlay {
        if overlay.shape == shape { return overlay }
        if !isSquare(shape) {
            if !isSquare(overlay.shape) && shape != .rectangle {
                var result = overlay
                result.shape = shape
                return result
            }
            guard let original = overlay.shapeOriginalBounds else {
                var result = overlay
                result.shape = shape
                return result
            }
            let baseSide = min(original.width, original.height)
            let scale = min(overlay.bounds.width, overlay.bounds.height) / baseSide
            let width = original.width * scale
            let height = original.height * scale
            let restored = VideoRect(
                x: overlay.bounds.x + overlay.bounds.width / 2 - width / 2,
                y: overlay.bounds.y + overlay.bounds.height / 2 - height / 2,
                width: width, height: height)
            var result = overlay
            result.shape = shape
            result.bounds = restored
            result.sourceCrop = overlay.shapeOriginalCrop
            result.shapeOriginalBounds = shape == .rectangle ? nil : original
            result.shapeOriginalCrop = shape == .rectangle ? nil : overlay.shapeOriginalCrop
            return result
        }
        if isSquare(overlay.shape) {
            var result = overlay
            result.shape = shape
            return result
        }

        let bounds = overlay.bounds
        let side = min(bounds.width, bounds.height)
        if abs(bounds.width - bounds.height) < 0.00001 {
            var result = overlay
            result.shape = shape
            return result
        }
        let crop = overlay.sourceCrop ?? VideoRect(x: 0, y: 0, width: 1, height: 1)
        let cutX = (bounds.width - side) / (2 * bounds.width)
        let cutY = (bounds.height - side) / (2 * bounds.height)
        let squareCrop = VideoRect(
            x: crop.x + crop.width * cutX,
            y: crop.y + crop.height * cutY,
            width: crop.width * side / bounds.width,
            height: crop.height * side / bounds.height)
        let squareBounds = VideoRect(
            x: bounds.x + (bounds.width - side) / 2,
            y: bounds.y + (bounds.height - side) / 2,
            width: side, height: side)
        var result = overlay
        result.shape = shape
        result.bounds = squareBounds
        result.sourceCrop = squareCrop
        result.shapeOriginalBounds = overlay.shapeOriginalBounds ?? overlay.bounds
        result.shapeOriginalCrop = overlay.shapeOriginalBounds == nil ? overlay.sourceCrop : overlay.shapeOriginalCrop
        return result
    }
}
