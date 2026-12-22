import Foundation

/// Editing rules that mirror Core's DocumentEditor, applied to immutable document snapshots.
enum DocumentEdits {
    enum TextStyle {
        case bold, italic, underline
    }

    static func originalBounds(_ document: ShnappDocument) -> ImageRect {
        ImageRect(x: 0, y: 0, width: Double(document.pixelWidth), height: Double(document.pixelHeight))
    }

    static func canvas(_ document: ShnappDocument) -> ImageRect {
        document.expandedCanvasBounds ?? originalBounds(document)
    }

    /// The part of the canvas currently shown: the crop, or the whole canvas.
    static func viewport(_ document: ShnappDocument) -> ImageRect {
        document.crop ?? canvas(document)
    }

    static func orderedAnnotations(_ document: ShnappDocument) -> [Annotation] {
        document.annotations.enumerated().sorted { first, second in
            let left = first.element, right = second.element
            let leftKey = (left.isFlattened ? 0 : 1, left.isFlattened ? left.flattenOrder : left.layerOrder,
                           left.layerOrder, first.offset)
            let rightKey = (right.isFlattened ? 0 : 1, right.isFlattened ? right.flattenOrder : right.layerOrder,
                            right.layerOrder, second.offset)
            return leftKey < rightKey
        }.map(\.element)
    }

    static func editableIDs(_ document: ShnappDocument) -> [UUID] {
        document.annotations.filter { !$0.isFlattened && !$0.hiddenByCrop }.map(\.id)
    }

    // MARK: Adding, changing, removing

    static func add(_ document: ShnappDocument, _ annotation: Annotation) -> ShnappDocument? {
        guard !document.annotations.contains(where: { $0.id == annotation.id }) else { return nil }
        var mark = prepared(annotation)
        if mark.layerOrder == 0, let highest = document.annotations.map(\.layerOrder).max(), highest > 0 {
            mark.layerOrder = highest == Int.max ? highest : highest + 1
        }
        if mark.kind == AnnotationKind.step.rawValue, stepNeedsExpansion(mark, document) {
            mark.stepExpandsCanvas = true
        }
        var next = expandCanvas(document, contents: [mark], updatedIDs: nil)
        next.annotations.append(mark)
        next.annotations = renumberSteps(next.annotations)
        return finalize(next)
    }

    /// Replaces one editable mark, keeping its crop visibility and layer position.
    static func update(_ document: ShnappDocument, _ replacement: Annotation, trimmed: Bool = false) -> ShnappDocument {
        replace(document, [replacement.id: replacement], trimmed: trimmed)
    }

    static func replace(_ document: ShnappDocument, _ replacements: [UUID: Annotation],
                        trimmed: Bool) -> ShnappDocument {
        var changed: [UUID: Annotation] = [:]
        var boundsChanged = false
        for previous in document.annotations {
            guard let requested = replacements[previous.id], !previous.isFlattened else { continue }
            var replacement = carry(visibleSource(document, previous), prepared(requested))
            if replacement.kind == AnnotationKind.step.rawValue,
               replacement.start != previous.start || replacement.stepDiameter != previous.stepDiameter,
               stepNeedsExpansion(replacement, document) {
                replacement.stepExpandsCanvas = true
            } else if replacement.kind != AnnotationKind.step.rawValue && replacement.stepExpandsCanvas {
                replacement.stepExpandsCanvas = false
            }
            if replacement.layerOrder == 0 && previous.layerOrder > 0 {
                replacement.layerOrder = previous.layerOrder
            }
            if replacement == previous {
                continue
            }
            boundsChanged = boundsChanged || replacement.kind != previous.kind || replacement.start != previous.start
                || replacement.end != previous.end || replacement.stepDiameter != previous.stepDiameter
                || replacement.stepExpandsCanvas != previous.stepExpandsCanvas
                || replacement.textBoxWidth != previous.textBoxWidth
                || replacement.textBoxHeight != previous.textBoxHeight
                || replacement.rotationDegrees != previous.rotationDegrees
                || replacement.flipHorizontal != previous.flipHorizontal
                || replacement.flipVertical != previous.flipVertical
                || replacement.visibilityClip != previous.visibilityClip
                || replacement.hiddenByCrop != previous.hiddenByCrop
                || replacement.calloutSide != previous.calloutSide
                || replacement.linePoints != previous.linePoints
            changed[previous.id] = replacement
        }
        guard !changed.isEmpty else { return document }
        var next = applyChanges(document, changed)
        if trimmed || boundsChanged {
            next = trim(next)
        }
        return finalize(next)
    }

    /// Moves marks by a whole-pixel offset. Their crop masks move with them.
    static func move(_ document: ShnappDocument, ids: Set<UUID>, dx: Double, dy: Double) -> ShnappDocument {
        guard dx != 0 || dy != 0 else { return document }
        var changed: [UUID: Annotation] = [:]
        for source in document.annotations where ids.contains(source.id) && !source.isFlattened && !source.hiddenByCrop {
            var moved = carry(visibleSource(document, source), shifted(source, dx: dx, dy: dy))
            if moved.kind == AnnotationKind.step.rawValue, stepNeedsExpansion(moved, document) {
                moved.stepExpandsCanvas = true
            }
            changed[source.id] = moved
        }
        guard !changed.isEmpty else { return document }
        return finalize(trim(applyChanges(document, changed)))
    }

    static func remove(_ document: ShnappDocument, ids: Set<UUID>) -> ShnappDocument {
        let remaining = document.annotations.filter { !ids.contains($0.id) || $0.isFlattened || $0.hiddenByCrop }
        guard remaining.count != document.annotations.count else { return document }
        var next = document
        next.annotations = renumberSteps(remaining)
        return finalize(trim(next))
    }

    /// Duplicates the visible, editable marks as copies placed just above their sources.
    static func clone(_ document: ShnappDocument, ids: Set<UUID>) -> (document: ShnappDocument, ids: [UUID])? {
        var clones: [Int: Annotation] = [:]
        for (index, source) in document.annotations.enumerated()
            where ids.contains(source.id) && !source.isFlattened && !source.hiddenByCrop {
            let visible = visibleSource(document, source)
            clones[index] = shiftedClone(visible, id: UUID(), dx: 12, dy: 12)
        }
        guard !clones.isEmpty else { return nil }
        var next = expandCanvas(document, contents: clones.keys.sorted().compactMap { clones[$0] }, updatedIDs: nil)
        var annotations: [Annotation] = []
        var newIDs: [UUID] = []
        for (index, source) in next.annotations.enumerated() {
            annotations.append(source)
            if let clone = clones[index] {
                annotations.append(clone)
                newIDs.append(clone.id)
            }
        }
        next.annotations = renumberSteps(annotations)
        return (finalize(next), newIDs)
    }

    /// Replaces editable marks with PNG pixels frozen into the background, in drawing order.
    static func flatten(_ document: ShnappDocument, rasters: [UUID: (png: String, bounds: ImageRect)]) -> ShnappDocument {
        var order = document.annotations.filter(\.isFlattened).map(\.flattenOrder).max() ?? 0
        var next = document
        for source in orderedAnnotations(document)
            where rasters[source.id] != nil && !source.isFlattened && !source.hiddenByCrop {
            guard let raster = rasters[source.id], let index = next.annotations.firstIndex(where: { $0.id == source.id })
            else { continue }
            order += 1
            var frozen = next.annotations[index]
            frozen.isFlattened = true
            frozen.rasterizedBounds = raster.bounds
            frozen.imagePngBase64 = raster.png
            frozen.imageSourceCrop = nil
            frozen.visibilityClip = nil
            frozen.visibilityPolygon = []
            frozen.flattenOrder = order
            frozen.rotationDegrees = 0
            frozen.flipHorizontal = false
            frozen.flipVertical = false
            next.annotations[index] = frozen
        }
        return finalize(next)
    }

    // MARK: Layers

    static func bringToFront(_ document: ShnappDocument, ids: Set<UUID>) -> ShnappDocument {
        let layers = orderedAnnotations(document).filter { !$0.isFlattened }
        let selected = layers.filter { ids.contains($0.id) }
        let rest = layers.filter { !ids.contains($0.id) }
        return withLayerRanks(document, rest + selected)
    }

    static func sendToBack(_ document: ShnappDocument, ids: Set<UUID>) -> ShnappDocument {
        let layers = orderedAnnotations(document).filter { !$0.isFlattened }
        let selected = layers.filter { ids.contains($0.id) }
        let rest = layers.filter { !ids.contains($0.id) }
        return withLayerRanks(document, selected + rest)
    }

    private static func withLayerRanks(_ document: ShnappDocument, _ order: [Annotation]) -> ShnappDocument {
        var ranks: [UUID: Int] = [:]
        for (index, annotation) in order.enumerated() {
            ranks[annotation.id] = index + 1
        }
        var next = document
        next.annotations = document.annotations.map { annotation in
            guard !annotation.isFlattened, let rank = ranks[annotation.id], annotation.layerOrder != rank else {
                return annotation
            }
            var ranked = annotation
            ranked.layerOrder = rank
            return ranked
        }
        return next == document ? document : next
    }

    // MARK: Crop

    /// Narrows the visible area to a whole-pixel rectangle, and never beyond the current viewport.
    static func applyCrop(_ document: ShnappDocument, rect: ImageRect) -> ShnappDocument? {
        let current = viewport(document)
        guard let next = intersectPixelCrop(rect, current) else { return nil }
        guard next != current else { return document }
        var baseCrop = document.baseImageCrop
        var hideOriginal = document.hideOriginalImage
        if let previousMask = baseCrop {
            baseCrop = previousMask.intersection(next)
            hideOriginal = hideOriginal || baseCrop == nil
        }
        hideOriginal = hideOriginal || next.intersection(originalBounds(document)) == nil
        var result = document
        result.crop = next
        result.baseImageCrop = baseCrop
        result.hideOriginalImage = hideOriginal
        result.annotations = cropCalloutVisibility(document.annotations, viewport: next)
        return result
    }

    /// Shows the full canvas again, restoring marks that a crop had hidden or clipped.
    static func resetCrop(_ document: ShnappDocument) -> ShnappDocument {
        guard document.crop != nil || document.hideOriginalImage || document.baseImageCrop != nil else {
            return document
        }
        var next = document
        next.crop = nil
        next.baseImageCrop = nil
        next.hideOriginalImage = false
        next.annotations = document.annotations.map { annotation in
            guard annotation.hiddenByCrop || annotation.visibilityClip != nil else { return annotation }
            var restored = annotation
            restored.hiddenByCrop = false
            restored.visibilityClip = nil
            restored.visibilityPolygon = []
            return restored
        }
        return finalize(trim(next))
    }

    static func intersectPixelCrop(_ crop: ImageRect, _ viewport: ImageRect) -> ImageRect? {
        guard crop.width > 0, crop.height > 0 else { return nil }
        var left = max(crop.x, viewport.x)
        var top = max(crop.y, viewport.y)
        var right = min(crop.right, viewport.right)
        var bottom = min(crop.bottom, viewport.bottom)
        guard right > left, bottom > top else { return nil }
        left = max(viewport.x, floor(left))
        top = max(viewport.y, floor(top))
        right = min(viewport.right, ceil(right))
        bottom = min(viewport.bottom, ceil(bottom))
        return ImageRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    // MARK: Text formatting

    static func applyStyle(_ annotation: Annotation, range: Range<Int>, style: TextStyle) -> Annotation {
        let length = annotation.text.utf16.count
        var flags = Array(repeating: (bold: false, italic: false, underline: false), count: length)
        for run in annotation.textStyleRuns {
            let upper = min(length, run.start + run.length)
            guard run.start < upper else { continue }
            for index in run.start..<upper {
                flags[index] = (run.bold, run.italic, run.underline)
            }
        }
        let lower = max(0, range.lowerBound)
        let upper = min(length, range.upperBound)
        guard lower < upper else { return annotation }
        let clamped = lower..<upper
        func has(_ flag: (bold: Bool, italic: Bool, underline: Bool)) -> Bool {
            switch style {
            case .bold: flag.bold
            case .italic: flag.italic
            case .underline: flag.underline
            }
        }
        let turnOn = !clamped.allSatisfy { has(flags[$0]) }
        for index in clamped {
            switch style {
            case .bold: flags[index].bold = turnOn
            case .italic: flags[index].italic = turnOn
            case .underline: flags[index].underline = turnOn
            }
        }

        var runs: [TextStyleRun] = []
        var index = 0
        while index < length {
            let flag = flags[index]
            guard flag.bold || flag.italic || flag.underline else {
                index += 1
                continue
            }
            var end = index + 1
            while end < length, flags[end].bold == flag.bold, flags[end].italic == flag.italic,
                  flags[end].underline == flag.underline {
                end += 1
            }
            runs.append(TextStyleRun(start: index, length: end - index, bold: flag.bold,
                                     italic: flag.italic, underline: flag.underline))
            index = end
        }
        var result = annotation
        result.textStyleRuns = runs
        return prepared(result)
    }

    /// Keeps a text mark's end point at its measured size, as Core requires.
    static func prepared(_ annotation: Annotation) -> Annotation {
        guard annotation.kind == AnnotationKind.text.rawValue else { return annotation }
        var mark = annotation
        let size = TextMetrics.size(for: annotation)
        mark.end = ImagePoint(x: annotation.start.x + Double(size.width), y: annotation.start.y + Double(size.height))
        return mark
    }

    // MARK: Canvas growth

    /// Marks that reach past the canvas grow the transparent area around the original image.
    static func expandCanvas(_ document: ShnappDocument, contents: [Annotation], updatedIDs: Set<UUID>?) -> ShnappDocument {
        var bounds = canvas(document)
        var crop = document.crop
        var baseCrop = document.baseImageCrop
        var annotations = document.annotations
        for content in contents {
            let area = content.kind == AnnotationKind.step.rawValue && !content.stepExpandsCanvas && !content.isFlattened
                ? content.bounds : content.contentBounds
            bounds = bounds.union(area)
            if let clip = content.visibilityClip {
                bounds = bounds.union(clip)
            }
            if let visible = crop, !visible.contains(area) {
                if !document.hideOriginalImage {
                    baseCrop = baseCrop ?? visible
                }
                annotations = clipExisting(annotations, visible: visible, updatedIDs: updatedIDs)
                crop = visible.union(area)
            }
        }

        if bounds == canvas(document) && crop == document.crop && annotations == document.annotations {
            return document
        }
        var next = document
        next.expandedCanvasBounds = bounds == originalBounds(document) ? nil : bounds
        next.crop = crop
        next.baseImageCrop = baseCrop
        next.annotations = annotations
        return next
    }

    /// Shrinks the canvas to the original image plus the content that is still visible.
    static func trim(_ document: ShnappDocument) -> ShnappDocument {
        let original = originalBounds(document)
        var crop = document.crop
        let hideOriginal = document.hideOriginalImage
        var originalVisible: ImageRect?
        if let current = crop, !hideOriginal {
            originalVisible = (document.baseImageCrop ?? current).intersection(original)
        }

        var occupied = originalVisible
        var bounds = original
        var clipped: [Annotation]?
        for (index, annotation) in document.annotations.enumerated() where !annotation.hiddenByCrop {
            let content = annotation.contentBounds
            var visible: ImageRect? = content
            if let clip = annotation.visibilityClip, let unclipped = visible {
                visible = unclipped.intersection(clip)
            }
            if let activeCrop = crop, let clippedArea = visible {
                visible = clippedArea.intersection(activeCrop)
            }

            guard let remainder = visible else {
                if crop != nil {
                    var hidden = clipped ?? document.annotations
                    hidden[index] = annotation.withoutVisibility(hidden: true)
                    clipped = hidden
                }
                continue
            }

            if annotation.visibilityClip != remainder && (annotation.visibilityClip != nil || crop != nil && remainder != content) {
                var retained = clipped ?? document.annotations
                retained[index].visibilityClip = remainder
                clipped = retained
            }

            var canvasContent = remainder
            if crop == nil, annotation.kind == AnnotationKind.step.rawValue, !annotation.isFlattened,
               !annotation.stepExpandsCanvas, original.contains(annotation.start) {
                canvasContent = remainder.intersection(original)
                    ?? ImageRect(x: annotation.start.x, y: annotation.start.y, width: 1, height: 1)
            }
            bounds = bounds.union(canvasContent)
            if crop != nil {
                occupied = occupied.map { $0.union(remainder) } ?? remainder.wholePixels
            }
        }

        if crop != nil {
            crop = occupied?.wholePixels ?? ImageRect(x: original.x, y: original.y, width: 1, height: 1)
        }
        if let visibleCrop = crop {
            bounds = bounds.union(visibleCrop)
        }

        var baseCrop: ImageRect?
        if let area = originalVisible, let visibleArea = crop, area != visibleArea {
            baseCrop = area
        }
        if !hideOriginal, crop == bounds, baseCrop == nil {
            crop = nil
        }

        var next = document
        next.expandedCanvasBounds = bounds == original ? nil : bounds
        next.crop = crop
        next.baseImageCrop = baseCrop
        next.hideOriginalImage = hideOriginal
        next.annotations = clipped ?? document.annotations
        return next
    }

    static func renumberSteps(_ annotations: [Annotation]) -> [Annotation] {
        var result = annotations
        var number = 0
        for index in result.indices where result[index].kind == AnnotationKind.step.rawValue {
            if result[index].stepReset {
                number = 0
            }
            if result[index].isFlattened {
                number = result[index].stepNumber
                continue
            }
            number += 1
            result[index].stepNumber = number
        }
        return result
    }

    /// Reflows callouts after any change, then grows and trims the canvas around them.
    static func finalize(_ document: ShnappDocument) -> ShnappDocument {
        guard document.annotations.contains(where: { $0.kind == AnnotationKind.callout.rawValue && !$0.isFlattened })
        else {
            return document
        }
        var next = document
        next.annotations = CalloutLayout.reflow(document.annotations, image: originalBounds(document))
        let callouts = next.annotations.filter {
            $0.kind == AnnotationKind.callout.rawValue && !$0.hiddenByCrop && $0.visibilityClip == nil
        }
        if !callouts.isEmpty {
            next = expandCanvas(next, contents: callouts, updatedIDs: Set(callouts.map(\.id)))
            next = trim(next)
        }
        return next
    }

    // MARK: Internals

    private static func applyChanges(_ document: ShnappDocument, _ changed: [UUID: Annotation]) -> ShnappDocument {
        var next = expandCanvas(document, contents: Array(changed.values), updatedIDs: Set(changed.keys))
        for index in next.annotations.indices {
            if let replacement = changed[next.annotations[index].id] {
                next.annotations[index] = replacement
            }
        }
        next.annotations = renumberSteps(next.annotations)
        return next
    }

    private static func stepNeedsExpansion(_ step: Annotation, _ document: ShnappDocument) -> Bool {
        let content = step.contentBounds
        return !viewport(document).contains(content) || !originalBounds(document).contains(content)
    }

    private static func clipExisting(_ annotations: [Annotation], visible: ImageRect,
                                     updatedIDs: Set<UUID>?) -> [Annotation] {
        annotations.map { existing in
            if updatedIDs?.contains(existing.id) == true || existing.hiddenByCrop {
                return existing
            }
            let clip = existing.visibilityClip.map { $0.intersection(visible) } ?? visible
            guard let area = clip else {
                return existing.withoutVisibility(hidden: true)
            }
            var masked = existing
            masked.visibilityClip = area
            return masked
        }
    }

    private static func cropCalloutVisibility(_ annotations: [Annotation], viewport: ImageRect) -> [Annotation] {
        annotations.map { callout in
            guard callout.kind == AnnotationKind.callout.rawValue, !callout.hiddenByCrop else { return callout }
            let clip = callout.visibilityClip.map { $0.intersection(viewport) } ?? viewport
            let content = callout.contentBounds
            guard let visible = clip, visible.intersection(content) != nil else {
                return callout.withoutVisibility(hidden: true)
            }
            if visible.contains(content) {
                return callout
            }
            var clipped = callout
            clipped.visibilityClip = visible
            return clipped
        }
    }

    /// A mark's visible part under the current crop, so moves and clones keep their masks.
    static func visibleSource(_ document: ShnappDocument, _ source: Annotation) -> Annotation {
        guard !source.hiddenByCrop, let crop = document.crop else { return source }
        let visible = source.visibilityClip.map { $0.intersection(crop) } ?? crop
        guard let clip = visible else {
            return source.withoutVisibility(hidden: true)
        }
        var masked = source
        masked.visibilityClip = clip
        return masked
    }

    private static func carry(_ previous: Annotation, _ replacement: Annotation) -> Annotation {
        var result = replacement
        if previous.hiddenByCrop {
            return replacement.withoutVisibility(hidden: true)
        }
        guard let clip = previous.visibilityClip else {
            return replacement.withoutVisibility(hidden: false)
        }
        if replacement.start == previous.start, replacement.end == previous.end,
           replacement.imageSourceCrop == previous.imageSourceCrop,
           replacement.rotationDegrees == previous.rotationDegrees,
           replacement.flipHorizontal == previous.flipHorizontal,
           replacement.flipVertical == previous.flipVertical {
            result.visibilityClip = clip
            result.visibilityPolygon = previous.visibilityPolygon
            result.hiddenByCrop = false
            return result
        }

        let before = previous.bounds
        let after = replacement.bounds
        let scaleX = before.width > 0 ? after.width / before.width : 1
        let scaleY = before.height > 0 ? after.height / before.height : 1
        result.hiddenByCrop = false
        result.visibilityPolygon = []
        guard scaleX > 0, scaleY > 0 else {
            result.visibilityClip = clip
            return result
        }
        result.visibilityClip = ImageRect(
            x: after.x + (clip.x - before.x) * scaleX,
            y: after.y + (clip.y - before.y) * scaleY,
            width: clip.width * scaleX,
            height: clip.height * scaleY)
        return result
    }

    private static func shifted(_ annotation: Annotation, dx: Double, dy: Double) -> Annotation {
        var moved = annotation
        moved.start = offset(annotation.start, dx: dx, dy: dy)
        moved.end = offset(annotation.end, dx: dx, dy: dy)
        moved.linePoints = annotation.linePoints.map { offset($0, dx: dx, dy: dy) }
        moved.curveMidpoint = annotation.curveMidpoint.map { offset($0, dx: dx, dy: dy) }
        moved.visibilityPolygon = annotation.visibilityPolygon.map { offset($0, dx: dx, dy: dy) }
        return moved
    }

    private static func shiftedClone(_ source: Annotation, id: UUID, dx: Double, dy: Double) -> Annotation {
        var clone = shifted(source, dx: dx, dy: dy)
        clone.id = id
        if let clip = source.visibilityClip {
            clone.visibilityClip = ImageRect(x: clip.x + dx, y: clip.y + dy, width: clip.width, height: clip.height)
        }
        return clone
    }

    private static func offset(_ point: ImagePoint, dx: Double, dy: Double) -> ImagePoint {
        ImagePoint(x: point.x + dx, y: point.y + dy)
    }
}

extension Annotation {
    /// Drops any crop mask. A hidden mark keeps no mask, as Core requires.
    func withoutVisibility(hidden: Bool) -> Annotation {
        var copy = self
        copy.visibilityClip = nil
        copy.visibilityPolygon = []
        copy.hiddenByCrop = hidden
        return copy
    }
}
