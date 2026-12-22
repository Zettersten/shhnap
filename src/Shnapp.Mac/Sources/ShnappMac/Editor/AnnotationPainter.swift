import CoreImage
import ImageIO
import SwiftUI

struct RedactionAssets {
    let blurred: CGImage?
    let pixelated: CGImage?

    static func make(from base: CGImage) -> RedactionAssets {
        let input = CIImage(cgImage: base)
        let context = CIContext()
        let blur = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 12])
            .cropped(to: input.extent)
        let pixelate = input.applyingFilter("CIPixellate", parameters: [
            kCIInputScaleKey: 16,
            kCIInputCenterKey: CIVector(x: 0, y: 0),
        ]).cropped(to: input.extent)
        return RedactionAssets(blurred: context.createCGImage(blur, from: input.extent),
                               pixelated: context.createCGImage(pixelate, from: input.extent))
    }
}

/// Everything a paint pass needs besides the marks themselves.
struct PaintEnvironment {
    let base: CGImage
    let assets: RedactionAssets
}

/// Decodes each embedded PNG once; canvas redraws happen on every pointer move.
@MainActor
final class PixelCache {
    static let shared = PixelCache()
    private var images: [String: CGImage] = [:]

    func image(for payload: String) -> CGImage? {
        let key = "\(payload.utf8.count)|\(payload.prefix(96))|\(payload.suffix(96))"
        if let cached = images[key] {
            return cached
        }
        guard let data = Data(base64Encoded: payload),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        if images.count > 64 {
            images.removeAll()
        }
        images[key] = image
        return image
    }
}

/// Draws the capture and its marks. The canvas and the exported PNG both use this path.
@MainActor
enum AnnotationPainter {
    static func paintDocument(_ document: ShnappDocument, environment: PaintEnvironment, skipping: UUID? = nil,
                              into context: inout GraphicsContext) {
        paintBase(document, environment: environment, into: &context)
        let ordered = DocumentEdits.orderedAnnotations(document)
        for (index, mark) in ordered.enumerated() where mark.id != skipping && !mark.hiddenByCrop {
            paint(mark, backdrop: Array(ordered[..<index]), environment: environment, into: &context)
        }
    }

    static func paintBase(_ document: ShnappDocument, environment: PaintEnvironment,
                          into context: inout GraphicsContext) {
        guard !document.hideOriginalImage else { return }
        let base = environment.base
        context.drawLayer { layer in
            if let visible = document.baseImageCrop {
                layer.clip(to: Path(visible.cgRect))
            }
            layer.draw(Image(decorative: base, scale: 1),
                       in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        }
    }

    static func color(_ annotation: Annotation) -> Color {
        Color(argb: annotation.strokeArgb)
    }

    static func paint(_ mark: Annotation, backdrop: [Annotation], environment: PaintEnvironment,
                      into context: inout GraphicsContext) {
        guard !mark.hiddenByCrop else { return }
        context.drawLayer { layer in
            if let clip = mark.visibilityClip {
                layer.clip(to: Path(clip.cgRect))
            }
            if !mark.visibilityPolygon.isEmpty {
                var polygon = Path()
                for (index, point) in mark.visibilityPolygon.enumerated() {
                    let location = CGPoint(x: point.x, y: point.y)
                    if index == 0 { polygon.move(to: location) } else { polygon.addLine(to: location) }
                }
                polygon.closeSubpath()
                layer.clip(to: polygon)
            }
            if mark.isFlattened {
                paintFlattened(mark, into: &layer)
                return
            }
            switch AnnotationKind(rawValue: mark.kind) {
            case .rectangle?, .ellipse?, .shape?:
                paintShape(mark, into: &layer)
            case .redaction?:
                paintRedaction(mark, environment: environment, into: &layer)
            case .line?, .arrow?:
                paintLine(mark, into: &layer)
            case .text?:
                paintText(mark, into: &layer)
            case .step?:
                paintStep(mark, into: &layer)
            case .image?:
                paintImage(mark, into: &layer)
            case .callout?:
                paintCallout(mark, into: &layer)
            case .magnify?:
                paintMagnify(mark, backdrop: backdrop, environment: environment, into: &layer)
            case nil:
                break
            }
        }
    }

    // MARK: Shapes

    private static func strokeStyle(_ annotation: Annotation) -> StrokeStyle {
        let width = CGFloat(max(annotation.strokeWidth, 0.5))
        let dash: [CGFloat]
        switch annotation.linePattern {
        case "Dashed": dash = [width * 3, width * 2]
        case "Dotted": dash = [0.01, width * 2.5]
        default: dash = []
        }
        return StrokeStyle(lineWidth: width, lineCap: annotation.linePattern == "Dotted" ? .round : .butt,
                           lineJoin: .round, dash: dash)
    }

    private static func polygon(_ points: [CGPoint], closed: Bool) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for point in points.dropFirst() {
                path.addLine(to: point)
            }
            if closed {
                path.closeSubpath()
            }
        }
    }

    private static func paintShape(_ mark: Annotation, into context: inout GraphicsContext) {
        let rect = mark.rect.cgRect
        let path: Path
        let closed: Bool
        switch AnnotationKind(rawValue: mark.kind) {
        case .rectangle?:
            path = Path(rect)
            closed = true
        case .ellipse?:
            path = Path(ellipseIn: rect)
            closed = true
        default:
            let points = BasicShapes.outline(mark.shapeKind, in: rect)
            path = polygon(points, closed: BasicShapes.isClosed(mark.shapeKind))
            closed = BasicShapes.isClosed(mark.shapeKind)
        }
        context.drawLayer { layer in
            layer.concatenate(ContentTransform(mark).affine)
            if closed && mark.fillArgb >> 24 != 0 {
                layer.fill(path, with: .color(Color(argb: mark.fillArgb)))
            }
            if !mark.hideOutline && mark.strokeWidth > 0 {
                layer.stroke(path, with: .color(color(mark)), style: strokeStyle(mark))
            }
        }
    }

    private static func paintRedaction(_ mark: Annotation, environment: PaintEnvironment,
                                       into context: inout GraphicsContext) {
        let transform = ContentTransform(mark)
        let area = Path(mark.rect.cgRect).applying(transform.affine)
        let image: CGImage?
        switch mark.redactionMode {
        case "Blur": image = environment.assets.blurred
        case "Pixelate": image = environment.assets.pixelated
        default:
            let fill = mark.fillArgb >> 24 != 0 ? Color(argb: mark.fillArgb) : Color.black
            context.fill(area, with: .color(fill))
            return
        }
        guard let image else {
            context.fill(area, with: .color(.black))
            return
        }
        context.drawLayer { layer in
            layer.clip(to: area)
            layer.draw(Image(decorative: image, scale: 1),
                       in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    private static func paintImage(_ mark: Annotation, into context: inout GraphicsContext) {
        guard let payload = mark.imagePngBase64, var image = PixelCache.shared.image(for: payload) else { return }
        if let crop = mark.imageSourceCrop, let cropped = image.cropping(to: crop.cgRect) {
            image = cropped
        }
        let rect = mark.rect.cgRect
        context.drawLayer { layer in
            layer.concatenate(ContentTransform(mark).affine)
            layer.draw(Image(decorative: image, scale: 1), in: rect)
        }
    }

    private static func paintFlattened(_ mark: Annotation, into context: inout GraphicsContext) {
        guard let payload = mark.imagePngBase64, let image = PixelCache.shared.image(for: payload),
              let bounds = mark.rasterizedBounds else { return }
        context.draw(Image(decorative: image, scale: 1), in: bounds.cgRect)
    }

    // MARK: Lines

    private static func paintLine(_ mark: Annotation, into context: inout GraphicsContext) {
        let points = mark.linePath.map(\.cgPoint)
        guard let first = points.first, let last = points.last else { return }
        var path = Path()
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        context.drawLayer { layer in
            layer.concatenate(ContentTransform(mark).affine)
            layer.stroke(path, with: .color(color(mark)), style: strokeStyle(mark))
            let secondToLast = points.count >= 2 ? points[points.count - 2] : first
            let second = points.count >= 2 ? points[1] : last
            drawCap(mark.effectiveEndCap, at: last, from: secondToLast, mark: mark, into: &layer)
            drawCap(mark.effectiveStartCap, at: first, from: second, mark: mark, into: &layer)
        }
    }

    private static func drawCap(_ cap: String, at tip: CGPoint, from other: CGPoint, mark: Annotation,
                                into context: inout GraphicsContext) {
        guard cap != "None" else { return }
        let angle = atan2(tip.y - other.y, tip.x - other.x)
        let size = max(10, CGFloat(mark.strokeWidth) * 4)
        let left = CGPoint(x: tip.x - size * cos(angle - .pi / 6), y: tip.y - size * sin(angle - .pi / 6))
        let right = CGPoint(x: tip.x - size * cos(angle + .pi / 6), y: tip.y - size * sin(angle + .pi / 6))
        switch cap {
        case "OpenArrow":
            var head = Path()
            head.move(to: left)
            head.addLine(to: tip)
            head.addLine(to: right)
            context.stroke(head, with: .color(color(mark)), style: strokeStyle(mark))
        case "Circle":
            let radius = max(4, CGFloat(mark.strokeWidth) * 1.5)
            let dot = Path(ellipseIn: CGRect(x: tip.x - radius, y: tip.y - radius, width: radius * 2, height: radius * 2))
            context.fill(dot, with: .color(color(mark)))
        case "Diamond":
            let half = max(4, CGFloat(mark.strokeWidth) * 1.5)
            let diamond = polygon([CGPoint(x: tip.x, y: tip.y - half), CGPoint(x: tip.x + half, y: tip.y),
                                   CGPoint(x: tip.x, y: tip.y + half), CGPoint(x: tip.x - half, y: tip.y)], closed: true)
            context.fill(diamond, with: .color(color(mark)))
        case "Bar":
            var bar = Path()
            let normal = angle + .pi / 2
            let half = size / 2
            bar.move(to: CGPoint(x: tip.x - half * cos(normal), y: tip.y - half * sin(normal)))
            bar.addLine(to: CGPoint(x: tip.x + half * cos(normal), y: tip.y + half * sin(normal)))
            context.stroke(bar, with: .color(color(mark)), style: strokeStyle(mark))
        default:
            var head = Path()
            head.move(to: tip)
            head.addLine(to: left)
            head.addLine(to: right)
            head.closeSubpath()
            context.fill(head, with: .color(color(mark)))
        }
    }

    // MARK: Text

    private static func paintText(_ mark: Annotation, into context: inout GraphicsContext) {
        let padding = CGFloat(mark.textPadding)
        let size = TextMetrics.size(for: mark)
        let fixed = mark.textBoxWidth > 0
        let origin = mark.start.cgPoint
        let box = CGRect(origin: origin, size: size)
        let wrap: CGFloat? = fixed ? max(1, size.width - 2 * padding) : nil
        let maxHeight: CGFloat? = fixed && mark.textBoxHeight > 0 ? size.height - 2 * padding : nil
        let layout = TextMetrics.layout(mark, wrapWidth: wrap, maxHeight: maxHeight)

        context.drawLayer { layer in
            layer.concatenate(ContentTransform(mark).affine)
            if mark.textBorderArgb >> 24 != 0, mark.textBorderWidth > 0 {
                let width = CGFloat(mark.textBorderWidth)
                layer.stroke(Path(box.insetBy(dx: width / 2, dy: width / 2)),
                             with: .color(Color(argb: mark.textBorderArgb)), lineWidth: width)
            }
            if fixed {
                layer.clip(to: Path(box))
            }
            var top = padding
            if fixed && mark.textBoxHeight > 0 {
                let free = size.height - 2 * padding - layout.contentHeight
                switch mark.textVerticalAlignment {
                case "Middle": top += free / 2
                case "Bottom": top += free
                default: break
                }
            }
            let available = fixed ? size.width - 2 * padding : layout.contentWidth
            for (index, line) in layout.lines.enumerated() {
                let y = origin.y + top + CGFloat(index) * layout.lineHeight
                var x = origin.x + padding
                var gap: CGFloat = 0
                switch mark.textAlignment {
                case "Center": x += (available - line.width) / 2
                case "Right": x += available - line.width
                case "Justify" where fixed && !line.endsParagraph:
                    gap = justifiedGap(line, available: available)
                default: break
                }
                for segment in line.segments {
                    drawSegment(segment, at: CGPoint(x: x, y: y), layout: layout, color: color(mark), into: &layer)
                    x += segment.width + (segment.isSpace ? gap * CGFloat(segment.text.count) : 0)
                }
            }
        }
    }

    /// The extra advance each space between words receives so the line fills the box width.
    private static func justifiedGap(_ line: TextLine, available: CGFloat) -> CGFloat {
        let extra = available - line.width
        guard extra > 0, let first = line.segments.firstIndex(where: { !$0.isSpace }),
              let last = line.segments.lastIndex(where: { !$0.isSpace }), first < last else { return 0 }
        let gaps = line.segments[first...last].filter(\.isSpace).reduce(0) { $0 + $1.text.count }
        return gaps > 0 ? extra / CGFloat(gaps) : 0
    }

    private static func drawSegment(_ segment: TextSegment, at point: CGPoint, layout: TextLayoutResult,
                                    color: Color, into context: inout GraphicsContext) {
        let font = TextMetrics.font(family: layout.family, size: layout.fontSize,
                                    bold: segment.bold || layout.baseBold,
                                    italic: segment.italic || layout.baseItalic)
        let text = Text(segment.text)
            .font(Font(font))
            .foregroundStyle(color)
            .kerning(layout.letterSpacing)
            .underline(segment.underline)
        context.draw(text, at: point, anchor: .topLeading)
    }

    // MARK: Steps and callouts

    private static func paintStep(_ mark: Annotation, into context: inout GraphicsContext) {
        let center = mark.start.cgPoint
        let radius = CGFloat(mark.stepDiameter) / 2
        let circle = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                            width: radius * 2, height: radius * 2))
        let ring = Path(ellipseIn: CGRect(x: center.x - radius - 1, y: center.y - radius - 1,
                                          width: radius * 2 + 2, height: radius * 2 + 2))
        context.stroke(ring, with: .color(.white), lineWidth: 2)
        context.fill(circle, with: .color(color(mark)))
        let textColor = mark.stepTextArgb != 0 ? Color(argb: mark.stepTextArgb) : Color.white
        let label = Text(StepLabel.text(for: mark.stepNumber, format: mark.stepLabelFormat))
            .font(.system(size: CGFloat(mark.stepDiameter) * 0.5, weight: .semibold))
            .foregroundStyle(textColor)
        context.draw(label, at: center, anchor: .center)
    }

    static func calloutSideEntry(_ mark: Annotation) -> CGPoint {
        let box = CalloutLayout.calloutBox(mark)
        let anchor = mark.start
        switch mark.calloutSide {
        case "Left": return CGPoint(x: box.right, y: min(max(anchor.y, box.y + 18), box.bottom - 18))
        case "Bottom": return CGPoint(x: min(max(anchor.x, box.x + 18), box.right - 18), y: box.y)
        case "Top": return CGPoint(x: min(max(anchor.x, box.x + 18), box.right - 18), y: box.bottom)
        default: return CGPoint(x: box.x, y: min(max(anchor.y, box.y + 18), box.bottom - 18))
        }
    }

    private static func paintCallout(_ mark: Annotation, into context: inout GraphicsContext) {
        guard mark.textBoxWidth > 0, mark.textBoxHeight > 0 else { return }
        let box = CalloutLayout.calloutBox(mark).cgRect
        let anchor = mark.start.cgPoint
        let entry = calloutSideEntry(mark)
        var leader = Path()
        leader.move(to: anchor)
        leader.addLine(to: entry)
        context.stroke(leader, with: .color(color(mark)), lineWidth: max(1.5, CGFloat(mark.strokeWidth)))
        let boxPath = Path(roundedRect: box, cornerRadius: 10)
        let fill = mark.fillArgb >> 24 != 0 ? Color(argb: mark.fillArgb) : Color.white.opacity(0.96)
        context.fill(boxPath, with: .color(fill))
        context.stroke(boxPath, with: .color(color(mark)), lineWidth: 2)

        let layout = TextMetrics.layout(mark, wrapWidth: max(1, box.width - 36), maxHeight: nil)
        let textColor = mark.calloutTextArgb != 0 ? Color(argb: mark.calloutTextArgb) : Color(argb: 0xFF1F2328)
        for (index, line) in layout.lines.enumerated() {
            var x = box.minX + 18
            let y = box.minY + 18 + CGFloat(index) * layout.lineHeight
            for segment in line.segments {
                drawSegment(segment, at: CGPoint(x: x, y: y), layout: layout, color: textColor, into: &context)
                x += segment.width
            }
        }

        let radius: CGFloat = 12
        let badge = Path(ellipseIn: CGRect(x: anchor.x - radius, y: anchor.y - radius, width: radius * 2, height: radius * 2))
        context.fill(badge, with: .color(color(mark)))
        context.draw(Text("\(mark.calloutNumber)")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white), at: anchor, anchor: .center)
    }

    // MARK: Magnifier

    private static func paintMagnify(_ mark: Annotation, backdrop: [Annotation], environment: PaintEnvironment,
                                     into context: inout GraphicsContext) {
        let transform = ContentTransform(mark)
        let local = mark.rect.cgRect
        let lens = mark.magnifyShape == "Rectangle"
            ? Path(local).applying(transform.affine)
            : Path(ellipseIn: local).applying(transform.affine)
        let zoom = CGFloat(max(1.25, min(8, mark.magnifyZoom == 0 ? 2 : mark.magnifyZoom)))
        let center = transform.forward(CGPoint(x: local.midX, y: local.midY))
        let magnification = CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom,
                                              tx: center.x - zoom * center.x, ty: center.y - zoom * center.y)

        context.drawLayer { layer in
            layer.clip(to: lens)
            layer.drawLayer { magnified in
                magnified.concatenate(magnification)
                paintBase(environment: environment, into: &magnified)
                for item in backdrop where item.kind != AnnotationKind.magnify.rawValue {
                    paint(item, backdrop: [], environment: environment, into: &magnified)
                }
            }
        }
        context.stroke(lens, with: .color(color(mark)), style: strokeStyle(mark))
    }

    private static func paintBase(environment: PaintEnvironment, into context: inout GraphicsContext) {
        let base = environment.base
        context.draw(Image(decorative: base, scale: 1),
                     in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
    }
}
