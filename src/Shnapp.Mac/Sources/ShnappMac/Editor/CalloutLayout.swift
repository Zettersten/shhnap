import CoreGraphics
import Foundation

/// Places numbered callout text outside the capture, matching Core's CalloutLayout rules.
enum CalloutLayout {
    private static let imageGap = 36.0
    private static let boxGap = 14.0

    /// Returns the annotations with every visible callout measured, numbered, and placed.
    static func reflow(_ annotations: [Annotation], image: ImageRect) -> [Annotation] {
        guard annotations.contains(where: { $0.kind == AnnotationKind.callout.rawValue && !$0.isFlattened }) else {
            return annotations
        }

        var occupied = annotations
            .filter { $0.kind != AnnotationKind.callout.rawValue && !$0.hiddenByCrop }
            .map(obstacleBounds)
        var result = annotations
        var number = 0
        for index in result.indices where result[index].kind == AnnotationKind.callout.rawValue {
            number += 1
            result[index].calloutNumber = number
            let item = result[index]
            if item.hiddenByCrop {
                continue
            }
            if item.isFlattened || item.visibilityClip != nil {
                if item.visibilityClip == nil {
                    occupied.append(item.rasterizedBounds ?? calloutBox(item))
                }
                continue
            }
            guard let size = measureBox(item) else { continue }
            let anchor = CGPoint(x: item.start.x, y: item.start.y)
            guard let placement = place(anchor: anchor, width: size.width, height: size.height,
                                        image: image, occupied: occupied) else { continue }
            var placed = item
            placed.end = ImagePoint(x: placement.box.x, y: placement.box.y)
            placed.textBoxWidth = size.width
            placed.textBoxHeight = size.height
            placed.calloutSide = placement.side
            result[index] = placed
            occupied.append(placed.transformedBounds(placement.box))
        }
        return result
    }

    static func calloutBox(_ item: Annotation) -> ImageRect {
        ImageRect(x: item.end.x, y: item.end.y, width: item.textBoxWidth, height: item.textBoxHeight)
    }

    /// Measures wrapped text the same way the Core does, so saved boxes match on both platforms.
    static func measureBox(_ item: Annotation) -> (width: Double, height: Double)? {
        guard !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let fontSize = item.fontSize
        let width = min(620, max(300, ceil(200 + fontSize * 6)))
        let available = width - 36
        var lineWidth = 0.0
        var lines = 1
        for character in item.text {
            if character == "\n" {
                lines += 1
                lineWidth = 0
                continue
            }
            let scalar = character.unicodeScalars.first?.value ?? 0
            let factor: Double = character.isWhitespace ? 0.42 : scalar >= 0x2E80 ? 1.1 : character.isUppercase ? 1.0 : 0.78
            let advance = fontSize * factor + item.textLetterSpacing
            if lineWidth > 0 && lineWidth + advance > available {
                lines += 1
                lineWidth = 0
            }
            lineWidth += advance
        }
        let lineHeight = item.textLineHeight > 0 ? item.textLineHeight : fontSize * 1.55
        let height = ceil(56 + Double(lines) * lineHeight)
        guard height <= 12_000 else { return nil }
        return (width, max(76, height))
    }

    private static func place(anchor: CGPoint, width: Double, height: Double, image: ImageRect,
                              occupied: [ImageRect]) -> (side: String, box: ImageRect)? {
        let sides = ["Right", "Left", "Bottom", "Top"]
        var bestScore = Double.infinity
        var bestSide = "Right"
        var best = ImageRect(x: 0, y: 0, width: 0, height: 0)
        for side in sides {
            let initial: ImageRect
            switch side {
            case "Right":
                initial = ImageRect(x: image.right + imageGap, y: (Double(anchor.y) - height / 2).rounded(.toNearestOrEven),
                                    width: width, height: height)
            case "Left":
                initial = ImageRect(x: image.x - imageGap - width, y: (Double(anchor.y) - height / 2).rounded(.toNearestOrEven),
                                    width: width, height: height)
            case "Bottom":
                initial = ImageRect(x: (Double(anchor.x) - width / 2).rounded(.toNearestOrEven), y: image.bottom + imageGap,
                                    width: width, height: height)
            default:
                initial = ImageRect(x: (Double(anchor.x) - width / 2).rounded(.toNearestOrEven), y: image.y - imageGap - height,
                                    width: width, height: height)
            }
            let edgeDistance: Double
            switch side {
            case "Right": edgeDistance = image.right - Double(anchor.x)
            case "Left": edgeDistance = Double(anchor.x) - image.x
            case "Bottom": edgeDistance = image.bottom - Double(anchor.y)
            default: edgeDistance = Double(anchor.y) - image.y
            }
            for attempt in 0..<128 {
                let slot = attempt == 0 ? 0 : (attempt + 1) / 2 * (attempt % 2 == 1 ? 1 : -1)
                var candidate = initial
                if side == "Left" || side == "Right" {
                    candidate.y = initial.y + Double(slot) * (height + boxGap)
                } else {
                    candidate.x = initial.x + Double(slot) * (width + boxGap)
                }
                if occupied.contains(where: { overlaps(candidate, inflate($0, boxGap / 2)) }) {
                    continue
                }

                let edge: ImagePoint
                let entry: ImagePoint
                switch side {
                case "Right":
                    edge = ImagePoint(x: image.right, y: Double(anchor.y))
                    entry = ImagePoint(x: candidate.x, y: clamp(Double(anchor.y), candidate.y + 18, candidate.bottom - 18))
                case "Left":
                    edge = ImagePoint(x: image.x, y: Double(anchor.y))
                    entry = ImagePoint(x: candidate.right, y: clamp(Double(anchor.y), candidate.y + 18, candidate.bottom - 18))
                case "Bottom":
                    edge = ImagePoint(x: Double(anchor.x), y: image.bottom)
                    entry = ImagePoint(x: clamp(Double(anchor.x), candidate.x + 18, candidate.right - 18), y: candidate.y)
                default:
                    edge = ImagePoint(x: Double(anchor.x), y: image.y)
                    entry = ImagePoint(x: clamp(Double(anchor.x), candidate.x + 18, candidate.right - 18), y: candidate.bottom)
                }
                if occupied.contains(where: { segmentCrosses(edge, entry, inflate($0, 3)) }) {
                    continue
                }

                let shift = Double(abs(slot)) * (side == "Left" || side == "Right" ? height + boxGap : width + boxGap)
                var score = max(0, edgeDistance) + shift * 0.45
                let anchorPoint = ImagePoint(x: Double(anchor.x), y: Double(anchor.y))
                score += Double(occupied.filter { segmentCrosses(anchorPoint, edge, inflate($0, 8)) }.count) * 500
                if score < bestScore {
                    bestScore = score
                    bestSide = side
                    best = candidate
                }
                break
            }
        }

        guard bestScore.isFinite else { return nil }
        return (bestSide, best)
    }

    private static func obstacleBounds(_ item: Annotation) -> ImageRect {
        if item.kind == AnnotationKind.step.rawValue {
            return ImageRect(x: item.start.x - item.stepDiameter / 2, y: item.start.y - item.stepDiameter / 2,
                             width: item.stepDiameter, height: item.stepDiameter)
        }
        return item.isFlattened ? (item.rasterizedBounds ?? item.bounds) : item.transformedBounds(item.bounds)
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(max(value, low), high)
    }

    private static func inflate(_ rect: ImageRect, _ amount: Double) -> ImageRect {
        ImageRect(x: rect.x - amount, y: rect.y - amount, width: rect.width + amount * 2, height: rect.height + amount * 2)
    }

    private static func overlaps(_ first: ImageRect, _ second: ImageRect) -> Bool {
        first.x < second.right && first.right > second.x && first.y < second.bottom && first.bottom > second.y
    }

    private static func segmentCrosses(_ start: ImagePoint, _ end: ImagePoint, _ rect: ImageRect) -> Bool {
        if rect.contains(start) || rect.contains(end) {
            return true
        }
        let dx = end.x - start.x
        let dy = end.y - start.y
        var near = 0.0
        var far = 1.0
        func clip(_ direction: Double, _ distance: Double) -> Bool {
            if abs(direction) < 1e-9 {
                return distance >= 0
            }
            let t = distance / direction
            if direction < 0 {
                near = max(near, t)
            } else {
                far = min(far, t)
            }
            return near <= far
        }
        return clip(-dx, start.x - rect.x) && clip(dx, rect.right - start.x)
            && clip(-dy, start.y - rect.y) && clip(dy, rect.bottom - start.y)
    }
}
