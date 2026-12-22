import CoreGraphics
import CoreImage
import CoreText
import CoreVideo
import Foundation

/// Composes the output frame at one project time. Preview and export both use it, so they match.
/// Layers draw bottom to top in the order Core's track order gives. Transitions, holds at clip edges, and fades follow Core's geometry.
actor VideoRenderer {
    private let root: URL
    private var sources: [UUID: VideoFrameSource] = [:]
    private var stills: [UUID: CIImage] = [:]
    private var textImages: [VideoTextOverlay: CIImage] = [:]
    /// Blends on the encoded sRGB values, as Windows does. Linear-light blending would make fades look brighter at the midpoint.
    private let context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: NSNull()])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init(root: URL) {
        self.root = root
    }

    /// Renders the frame at `time` into a pixel buffer of the project's size.
    func render(_ project: VideoProject, at time: VideoTime, into buffer: CVPixelBuffer) async throws {
        let image = try await compose(project, at: time)
        context.render(image, to: buffer, bounds: canvas(project), colorSpace: colorSpace)
    }

    /// A CGImage of the frame at `time`, for the preview.
    func previewImage(_ project: VideoProject, at time: VideoTime) async throws -> CGImage? {
        let image = try await compose(project, at: time)
        return context.createCGImage(image, from: canvas(project), format: .RGBA8, colorSpace: colorSpace)
    }

    /// Drops cached sources and stills when the project's media may have changed.
    func reset() {
        sources.removeAll()
        stills.removeAll()
        textImages.removeAll()
    }

    // MARK: Composition

    private func compose(_ project: VideoProject, at time: VideoTime) async throws -> CIImage {
        let canvasRect = canvas(project)
        var image = CIImage(color: .black).cropped(to: canvasRect)
        for row in VideoTracks.visualRows(project).reversed() where !project.hiddenLayerIds.contains(row) {
            image = try await composeRow(row, project: project, at: time, canvas: canvasRect, into: image)
        }
        return image.cropped(to: canvasRect)
    }

    private func composeRow(_ row: UUID, project: VideoProject, at time: VideoTime,
                            canvas: CGRect, into base: CIImage) async throws -> CIImage {
        let (lane, items) = rowItems(row, project: project)
        guard !items.isEmpty else { return base }
        var result = base

        for transition in project.transitions where transition.lane == lane {
            guard let span = VideoTransitionGeometry.span(of: transition, in: project),
                  span.start <= time, time < span.end,
                  let outgoing = items.first(where: { $0.id == transition.outgoingId }),
                  let incoming = items.first(where: { $0.id == transition.incomingId }) else { continue }
            let total = Double((span.end - span.start).ticks)
            let progress = total > 0 ? Double((time - span.start).ticks) / total : 1
            let sample = VideoTransitionGeometry.sample(transition.effect, progress: progress)
            let outgoingRect = rect(for: outgoing, canvas: canvas, project: project)
            if let backdrop = sample.backdropColor, let color = VideoColor.cgColor(backdrop) {
                result = CIImage(color: CIColor(cgColor: color)).cropped(to: outgoingRect).composited(over: result)
            }
            if let image = try await content(outgoing, at: clamped(time, to: outgoing), project: project, canvas: canvas) {
                result = place(image, in: outgoingRect, scale: sample.outgoingScale,
                               offsetX: sample.outgoingOffsetX, offsetY: sample.outgoingOffsetY,
                               opacity: sample.outgoingOpacity).composited(over: result)
            }
            if let image = try await content(incoming, at: clamped(time, to: incoming), project: project, canvas: canvas) {
                result = place(image, in: rect(for: incoming, canvas: canvas, project: project), scale: sample.incomingScale,
                               offsetX: sample.incomingOffsetX, offsetY: sample.incomingOffsetY,
                               opacity: sample.incomingOpacity).composited(over: result)
            }
            return result
        }

        guard let item = items.first(where: { $0.start <= time && time < $0.end }) else { return result }
        if let image = try await content(item, at: time, project: project, canvas: canvas) {
            var opacity = 1.0
            if case .base(let segment) = item.content {
                opacity = fade(segment, at: time)
            }
            result = place(image, in: rect(for: item, canvas: canvas, project: project), scale: 1, offsetX: 0,
                           offsetY: 0, opacity: opacity).composited(over: result)
        }
        return result
    }

    /// The clip content positioned in canvas coordinates, before transitions and fades.
    private func content(_ item: Item, at time: VideoTime, project: VideoProject, canvas: CGRect) async throws -> CIImage? {
        switch item.content {
        case .base(let segment):
            let sourceSeconds = (segment.sourceIn + (time - segment.start)).seconds
            guard let frame = try await frameImage(segment.assetId, seconds: sourceSeconds, project: project) else { return nil }
            return fit(frame, crop: nil, into: canvas)
        case .overlay(let overlay):
            let sourceSeconds = (overlay.sourceIn + (time - overlay.start)).seconds
            guard let frame = try await frameImage(overlay.assetId, seconds: sourceSeconds, project: project) else { return nil }
            let target = ciRect(overlay.bounds, canvas: canvas)
            let fitted = fit(frame, crop: overlay.sourceCrop, into: target)
            return masked(fitted, shape: overlay.shape, in: target)
        case .image(let overlay):
            guard let still = try await still(overlay.assetId, project: project) else { return nil }
            return fit(still, crop: overlay.sourceCrop, into: ciRect(overlay.bounds, canvas: canvas))
        case .text(let overlay):
            guard let image = textImage(overlay) else { return nil }
            let target = ciRect(overlay.bounds, canvas: canvas)
            return image.transformed(by: CGAffineTransform(translationX: target.minX, y: target.minY))
        }
    }

    private func place(_ image: CIImage, in rect: CGRect, scale: Double, offsetX: Double, offsetY: Double,
                       opacity: Double) -> CIImage {
        var result = image
        if scale != 1 || offsetX != 0 || offsetY != 0 {
            let cx = rect.midX
            let cy = rect.midY
            let transform = CGAffineTransform(translationX: -cx, y: -cy)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: cx + offsetX * rect.width, y: cy - offsetY * rect.height))
            result = result.transformed(by: transform)
        }
        if opacity < 1 {
            result = result.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(0, opacity)),
            ])
        }
        return result
    }

    // MARK: Layer items

    private struct Item {
        enum Content {
            case base(VideoSegment)
            case overlay(VideoOverlay)
            case image(VideoImageOverlay)
            case text(VideoTextOverlay)
        }

        let id: UUID
        let start: VideoTime
        let end: VideoTime
        let content: Content
    }

    private func rowItems(_ row: UUID, project: VideoProject) -> (VideoTransitionLane, [Item]) {
        if row == .coreEmpty {
            return (.video, project.videoSegments.map {
                Item(id: $0.id, start: $0.start, end: $0.end, content: .base($0))
            })
        }
        let overlays = project.videoOverlays.filter { VideoTracks.layer($0) == row }.map {
            Item(id: $0.id, start: $0.start, end: $0.end, content: .overlay($0))
        }
        if !overlays.isEmpty { return (.videoOverlay, overlays) }
        let images = project.imageOverlays.filter { VideoTracks.layer($0) == row }.map {
            Item(id: $0.id, start: $0.start, end: $0.end, content: .image($0))
        }
        if !images.isEmpty { return (.image, images) }
        let texts = project.textOverlays.filter { VideoTracks.layer($0) == row }.map {
            Item(id: $0.id, start: $0.start, end: $0.end, content: .text($0))
        }
        return (.text, texts)
    }

    private func rect(for item: Item, canvas: CGRect, project: VideoProject) -> CGRect {
        switch item.content {
        case .base: canvas
        case .overlay(let overlay): ciRect(overlay.bounds, canvas: canvas)
        case .image(let overlay): ciRect(overlay.bounds, canvas: canvas)
        case .text(let overlay): ciRect(overlay.bounds, canvas: canvas)
        }
    }

    /// Clamps a time to the item's own span, so a transition holds its first or last frame outside the clip.
    private func clamped(_ time: VideoTime, to item: Item) -> VideoTime {
        min(max(time, item.start), item.end - VideoTime(ticks: 1))
    }

    private func fade(_ segment: VideoSegment, at time: VideoTime) -> Double {
        var opacity = 1.0
        if segment.fadeIn > .zero, time < segment.start + segment.fadeIn {
            opacity = min(opacity, (time - segment.start).seconds / segment.fadeIn.seconds)
        }
        if segment.fadeOut > .zero, time > segment.end - segment.fadeOut {
            opacity = min(opacity, (segment.end - time).seconds / segment.fadeOut.seconds)
        }
        return max(0, opacity)
    }

    // MARK: Sources and images

    private func frameImage(_ assetId: UUID, seconds: Double, project: VideoProject) async throws -> CIImage? {
        if sources[assetId] == nil {
            let url = try CoreBridge.videoAssetURL(root: root, project: project, assetId: assetId)
            sources[assetId] = try await VideoFrameSource.make(url: url)
        }
        return sources[assetId]?.image(at: seconds)
    }

    private func still(_ assetId: UUID, project: VideoProject) async throws -> CIImage? {
        if let cached = stills[assetId] { return cached }
        let url = try CoreBridge.videoAssetURL(root: root, project: project, assetId: assetId)
        guard let image = ImageFiles.readImage(at: url) else { return nil }
        let ci = CIImage(cgImage: image)
        stills[assetId] = ci
        return ci
    }

    // MARK: Geometry helpers

    private func canvas(_ project: VideoProject) -> CGRect {
        CGRect(x: 0, y: 0, width: project.width, height: project.height)
    }

    /// Converts a top-left-origin video-pixel rectangle into Core Image's bottom-left coordinates.
    private func ciRect(_ bounds: VideoRect, canvas: CGRect) -> CGRect {
        CGRect(x: bounds.x, y: canvas.height - bounds.y - bounds.height, width: bounds.width, height: bounds.height)
    }

    /// Crops (normalized, top-left origin) and stretches an image to fill `rect`.
    private func fit(_ source: CIImage, crop: VideoRect?, into rect: CGRect) -> CIImage {
        var image = source
        let extent = source.extent
        if let crop {
            image = source.cropped(to: CGRect(
                x: extent.minX + crop.x * extent.width,
                y: extent.minY + (1 - crop.y - crop.height) * extent.height,
                width: crop.width * extent.width,
                height: crop.height * extent.height))
        }
        let cropped = image.extent
        guard cropped.width > 0, cropped.height > 0 else { return image }
        let transform = CGAffineTransform(translationX: -cropped.minX, y: -cropped.minY)
            .concatenating(CGAffineTransform(scaleX: rect.width / cropped.width, y: rect.height / cropped.height))
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
        return image.transformed(by: transform)
    }

    private func masked(_ image: CIImage, shape: VideoOverlayShape, in rect: CGRect) -> CIImage {
        guard let mask = shapeMask(shape, size: rect.size) else { return image }
        let positioned = mask.transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
        return image.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: positioned,
        ]).cropped(to: rect)
    }

    private func shapeMask(_ shape: VideoOverlayShape, size: CGSize) -> CIImage? {
        guard shape != .rectangle, shape != .square else { return nil }
        let width = max(1, Int(size.width.rounded()))
        let height = max(1, Int(size.height.rounded()))
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let box = CGRect(x: 0, y: 0, width: width, height: height)
        let path: CGPath
        switch shape {
        case .circle, .oval:
            path = CGPath(ellipseIn: box, transform: nil)
        case .squircle:
            path = VideoColor.squirclePath(in: box)
        case .roundedRectangle:
            let radius = min(box.width, box.height) * 0.2
            path = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
        case .rectangle, .square:
            return nil
        }
        bitmap.setFillColor(CGColor(gray: 0, alpha: 0))
        bitmap.fill(box)
        bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
        bitmap.addPath(path)
        bitmap.fillPath()
        guard let image = bitmap.makeImage() else { return nil }
        return CIImage(cgImage: image)
    }

    // MARK: Text

    private func textImage(_ overlay: VideoTextOverlay) -> CIImage? {
        var key = overlay
        key.id = .coreEmpty
        key.start = .zero
        key.duration = .zero
        key.zIndex = 0
        key.layerId = .coreEmpty
        if let cached = textImages[key] { return cached }
        guard let image = VideoTextRenderer.render(key) else { return nil }
        let ci = CIImage(cgImage: image)
        textImages[key] = ci
        return ci
    }
}

/// Parses the `#RRGGBB` and `#AARRGGBB` colors Core stores.
enum VideoColor {
    static func cgColor(_ hex: String) -> CGColor? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6 || digits.count == 8, let value = UInt32(digits, radix: 16) else { return nil }
        let alpha: UInt32 = digits.count == 8 ? (value >> 24) & 0xFF : 0xFF
        let colorBits = digits.count == 8 ? value & 0x00FF_FFFF : value
        return CGColor(
            srgbRed: CGFloat((colorBits >> 16) & 0xFF) / 255,
            green: CGFloat((colorBits >> 8) & 0xFF) / 255,
            blue: CGFloat(colorBits & 0xFF) / 255,
            alpha: CGFloat(alpha) / 255)
    }

    static func squirclePath(in box: CGRect) -> CGPath {
        let path = CGMutablePath()
        let center = CGPoint(x: box.midX, y: box.midY)
        let a = box.width / 2
        let b = box.height / 2
        let steps = 240
        for step in 0...steps {
            let theta = Double(step) / Double(steps) * 2 * Double.pi
            let c = cos(theta), s = sin(theta)
            let x = center.x + a * (c < 0 ? -1 : 1) * pow(abs(c), 0.5)
            let y = center.y + b * (s < 0 ? -1 : 1) * pow(abs(s), 0.5)
            if step == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        path.closeSubpath()
        return path
    }
}

/// Lays out one text overlay with Core Text. The bitmap is the overlay's bounds size, with the same colors and box style as Core's model.
enum VideoTextRenderer {
    static func render(_ overlay: VideoTextOverlay) -> CGImage? {
        let width = max(1, Int(overlay.bounds.width.rounded()))
        let height = max(1, Int(overlay.bounds.height.rounded()))
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let box = CGRect(x: 0, y: 0, width: width, height: height)
        let radius = overlay.cornerRadius

        if let background = overlay.backgroundColor.flatMap(VideoColor.cgColor) {
            bitmap.setFillColor(background)
            bitmap.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
            bitmap.fillPath()
        }
        if overlay.borderThickness > 0, let border = overlay.borderColor.flatMap(VideoColor.cgColor) {
            let inset = box.insetBy(dx: overlay.borderThickness / 2, dy: overlay.borderThickness / 2)
            bitmap.setStrokeColor(border)
            bitmap.setLineWidth(CGFloat(overlay.borderThickness))
            bitmap.addPath(CGPath(roundedRect: inset, cornerWidth: max(0, radius - overlay.borderThickness / 2),
                                  cornerHeight: max(0, radius - overlay.borderThickness / 2), transform: nil))
            bitmap.strokePath()
        }

        let font = styledFont(overlay)
        var alignment: CTTextAlignment = switch overlay.alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        }
        let paragraph = withUnsafeBytes(of: &alignment) { raw -> CTParagraphStyle in
            let setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size,
                                                  value: raw.baseAddress!)
            return CTParagraphStyleCreate([setting], 1)
        }
        let foreground = VideoColor.cgColor(overlay.color) ?? CGColor(gray: 1, alpha: 1)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): foreground,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
        ]
        let text = NSAttributedString(string: overlay.text, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let inset = box.insetBy(dx: overlay.padding, dy: overlay.padding)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil, inset.size, nil)
        let lines = CGRect(x: inset.minX, y: inset.minY + max(0, (inset.height - suggested.height) / 2),
                           width: inset.width, height: min(suggested.height, inset.height))
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                             CGPath(rect: lines, transform: nil), nil)
        CTFrameDraw(frame, bitmap)
        return bitmap.makeImage()
    }

    private static func styledFont(_ overlay: VideoTextOverlay) -> CTFont {
        let base = CTFontCreateWithName(overlay.fontFamily as CFString, CGFloat(overlay.fontSize), nil)
        var traits: CTFontSymbolicTraits = []
        if overlay.bold { traits.insert(.traitBold) }
        if overlay.italic { traits.insert(.traitItalic) }
        guard !traits.isEmpty,
              let styled = CTFontCreateCopyWithSymbolicTraits(base, CGFloat(overlay.fontSize), nil, traits, traits)
        else { return base }
        return styled
    }
}
