import AppKit
import SwiftUI

extension Color {
    /// Core stores colors as 0xAARRGGBB.
    init(argb: UInt32) {
        self.init(.sRGB,
                  red: Double((argb >> 16) & 0xFF) / 255,
                  green: Double((argb >> 8) & 0xFF) / 255,
                  blue: Double(argb & 0xFF) / 255,
                  opacity: Double(argb >> 24) / 255)
    }
}

enum ArgbColor {
    static func argb(from color: Color) -> UInt32 {
        let converted = NSColor(color).usingColorSpace(.sRGB) ?? .black
        func channel(_ value: CGFloat) -> UInt32 {
            UInt32(max(0, min(255, (value * 255).rounded())))
        }
        return channel(converted.alphaComponent) << 24
            | channel(converted.redComponent) << 16
            | channel(converted.greenComponent) << 8
            | channel(converted.blueComponent)
    }
}

extension ImagePoint {
    init(point: CGPoint) {
        self.init(x: Double(point.x), y: Double(point.y))
    }

    var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

extension ImageRect {
    /// Core's FromPoints: a normalized rectangle from two corners.
    init(start: ImagePoint, end: ImagePoint) {
        self.init(x: min(start.x, end.x), y: min(start.y, end.y),
                  width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    init(_ rect: CGRect) {
        self.init(x: Double(rect.minX), y: Double(rect.minY), width: Double(rect.width), height: Double(rect.height))
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    var center: CGPoint {
        CGPoint(x: x + width / 2, y: y + height / 2)
    }

    func contains(_ point: ImagePoint) -> Bool {
        point.x >= x && point.x <= right && point.y >= y && point.y <= bottom
    }

    /// Core's containment test, edges included.
    func contains(_ inner: ImageRect) -> Bool {
        inner.x >= x && inner.y >= y && inner.right <= right && inner.bottom <= bottom
    }

    func intersection(_ other: ImageRect) -> ImageRect? {
        let left = max(x, other.x)
        let top = max(y, other.y)
        let far = min(right, other.right)
        let low = min(bottom, other.bottom)
        guard far > left, low > top else { return nil }
        return ImageRect(x: left, y: top, width: far - left, height: low - top)
    }

    /// Smallest whole-pixel rectangle containing this one.
    var wholePixels: ImageRect {
        let left = floor(x)
        let top = floor(y)
        return ImageRect(x: left, y: top, width: ceil(right) - left, height: ceil(bottom) - top)
    }

    /// Smallest whole-pixel rectangle containing both rectangles.
    func union(_ other: ImageRect) -> ImageRect {
        let left = floor(min(x, other.x))
        let top = floor(min(y, other.y))
        let far = ceil(max(right, other.right))
        let low = ceil(max(bottom, other.bottom))
        return ImageRect(x: left, y: top, width: far - left, height: low - top)
    }

    /// Core's Inflate: grows a rectangle on every side, keeping at least one pixel of width and height.
    func inflated(_ amount: Double) -> ImageRect {
        ImageRect(x: x - amount, y: y - amount,
                  width: max(1, width) + amount * 2, height: max(1, height) + amount * 2)
    }
}

/// Maps local (unrotated, unmirrored) annotation coordinates to canvas coordinates: mirror, then rotate.
struct ContentTransform {
    let pivot: CGPoint
    let flipHorizontal: Bool
    let flipVertical: Bool
    let degrees: Double

    init(_ annotation: Annotation) {
        pivot = annotation.pivot.cgPoint
        flipHorizontal = annotation.flipHorizontal
        flipVertical = annotation.flipVertical
        degrees = ContentTransform.normalize(annotation.rotationDegrees)
    }

    static func normalize(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        var normalized = value.truncatingRemainder(dividingBy: 360)
        if normalized >= 180 {
            normalized -= 360
        } else if normalized < -180 {
            normalized += 360
        }
        return normalized == 0 ? 0 : normalized
    }

    var isIdentity: Bool {
        !flipHorizontal && !flipVertical && degrees == 0
    }

    private var cosine: CGFloat { Self.snap(cos(degrees * .pi / 180)) }
    private var sine: CGFloat { Self.snap(sin(degrees * .pi / 180)) }
    private var signX: CGFloat { flipHorizontal ? -1 : 1 }
    private var signY: CGFloat { flipVertical ? -1 : 1 }

    private static func snap(_ value: Double) -> CGFloat {
        if abs(value) < 1e-12 { return 0 }
        if abs(value - 1) < 1e-12 { return 1 }
        if abs(value + 1) < 1e-12 { return -1 }
        return CGFloat(value)
    }

    func forward(_ point: CGPoint) -> CGPoint {
        let mirrored = CGPoint(x: pivot.x + signX * (point.x - pivot.x), y: pivot.y + signY * (point.y - pivot.y))
        let dx = mirrored.x - pivot.x
        let dy = mirrored.y - pivot.y
        return CGPoint(x: pivot.x + dx * cosine - dy * sine, y: pivot.y + dx * sine + dy * cosine)
    }

    func inverse(_ point: CGPoint) -> CGPoint {
        let dx = point.x - pivot.x
        let dy = point.y - pivot.y
        let unrotated = CGPoint(x: dx * cosine + dy * sine, y: -dx * sine + dy * cosine)
        return CGPoint(x: pivot.x + signX * unrotated.x, y: pivot.y + signY * unrotated.y)
    }

    var affine: CGAffineTransform {
        let a = cosine * signX
        let b = sine * signX
        let c = -sine * signY
        let d = cosine * signY
        return CGAffineTransform(a: a, b: b, c: c, d: d,
                                 tx: pivot.x - (a * pivot.x + c * pivot.y),
                                 ty: pivot.y - (b * pivot.x + d * pivot.y))
    }
}

extension Annotation {
    var isLineKind: Bool {
        kind == AnnotationKind.line.rawValue || kind == AnnotationKind.arrow.rawValue
    }

    var isRectangleKind: Bool {
        [AnnotationKind.rectangle, .ellipse, .redaction, .image, .shape, .magnify].contains { $0.rawValue == kind }
    }

    /// Freehand or bendable lines have their own path, so their endpoints are not draggable.
    var hasLinePath: Bool {
        !linePoints.isEmpty || (allowCurves && curveMidpoint != nil)
    }

    var rect: ImageRect {
        ImageRect(start: start, end: end)
    }

    var effectiveStartCap: String {
        startCap != "None" ? startCap : (startArrow ? "Triangle" : "None")
    }

    var effectiveEndCap: String {
        endCap != "None" ? endCap : ((endArrow || kind == AnnotationKind.arrow.rawValue) ? "Triangle" : "None")
    }

    /// Points along the drawn path of a line, including its endpoints.
    var linePath: [ImagePoint] {
        if !linePoints.isEmpty {
            return linePoints
        }
        guard allowCurves, let midpoint = curveMidpoint else {
            return [start, end]
        }
        let control = ImagePoint(x: 2 * midpoint.x - (start.x + end.x) / 2, y: 2 * midpoint.y - (start.y + end.y) / 2)
        return (0...48).map { index in
            let t = Double(index) / 48
            let inverse = 1 - t
            return ImagePoint(x: inverse * inverse * start.x + 2 * inverse * t * control.x + t * t * end.x,
                              y: inverse * inverse * start.y + 2 * inverse * t * control.y + t * t * end.y)
        }
    }

    /// Core's Bounds: the normalized geometry in unrotated canvas coordinates.
    var bounds: ImageRect {
        switch AnnotationKind(rawValue: kind) {
        case .callout:
            let left = min(start.x, end.x)
            let top = min(start.y, end.y)
            return ImageRect(x: left, y: top,
                             width: max(start.x, end.x + textBoxWidth) - left,
                             height: max(start.y, end.y + textBoxHeight) - top)
        case .line?, .arrow?:
            let points = linePath
            let xs = points.map(\.x)
            let ys = points.map(\.y)
            let left = xs.min() ?? start.x
            let top = ys.min() ?? start.y
            return ImageRect(x: left, y: top, width: (xs.max() ?? end.x) - left, height: (ys.max() ?? end.y) - top)
        default:
            return rect
        }
    }

    /// The unrotated box used for selection, handles, and hit testing.
    var localBox: ImageRect {
        switch AnnotationKind(rawValue: kind) {
        case .step?:
            let radius = stepDiameter / 2
            return ImageRect(x: start.x - radius, y: start.y - radius, width: stepDiameter, height: stepDiameter)
        case .callout?:
            return ImageRect(x: end.x, y: end.y, width: textBoxWidth, height: textBoxHeight)
        default:
            return isFlattened ? (rasterizedBounds ?? bounds) : bounds
        }
    }

    /// Core's Pivot: the fixed center that rotation and mirroring use.
    var pivot: ImagePoint {
        switch AnnotationKind(rawValue: kind) {
        case .step?:
            return start
        case .callout?:
            return ImagePoint(x: end.x + textBoxWidth / 2, y: end.y + textBoxHeight / 2)
        default:
            let box = bounds
            return ImagePoint(x: box.x + box.width / 2, y: box.y + box.height / 2)
        }
    }

    func transformedBounds(_ box: ImageRect) -> ImageRect {
        let transform = ContentTransform(self)
        if transform.isIdentity {
            return box
        }
        let corners = [CGPoint(x: box.x, y: box.y), CGPoint(x: box.right, y: box.y),
                       CGPoint(x: box.right, y: box.bottom), CGPoint(x: box.x, y: box.bottom)]
            .map(transform.forward)
        let xs = corners.map(\.x)
        let ys = corners.map(\.y)
        let left = xs.min() ?? box.x
        let top = ys.min() ?? box.y
        return ImageRect(x: left, y: top, width: (xs.max() ?? box.right) - left, height: (ys.max() ?? box.bottom) - top)
    }

    /// Core's ContentBounds: every canvas pixel this mark can paint, used to grow the transparent canvas.
    var contentBounds: ImageRect {
        if isFlattened {
            return rasterizedBounds ?? bounds
        }
        if kind == AnnotationKind.step.rawValue {
            let radius = stepDiameter / 2 + 2
            return ImageRect(x: start.x - radius, y: start.y - radius, width: radius * 2, height: radius * 2)
        }
        if kind == AnnotationKind.callout.rawValue {
            return transformedBounds(bounds.inflated(max(12, strokeWidth / 2 + 2)))
        }
        let box = bounds
        let outlined = [AnnotationKind.rectangle, .ellipse, .shape, .magnify].contains { $0.rawValue == kind }
        if outlined && !hideOutline {
            return transformedBounds(box.inflated(strokeWidth / 2 + 1))
        }
        if isLineKind {
            let shaftOutset = max(0.75, strokeWidth / 2) + 1
            var content = box.inflated(shaftOutset)
            let dx = end.x - start.x
            let dy = end.y - start.y
            if dx * dx + dy * dy > 1 {
                let capOutset = max(10, strokeWidth * 3.5) + max(1, strokeWidth) / 2 + 1
                if effectiveStartCap != "None" {
                    content = includeRadius(content, start, capOutset)
                }
                if effectiveEndCap != "None" {
                    content = includeRadius(content, end, capOutset)
                }
            }
            return transformedBounds(content)
        }
        return transformedBounds(ImageRect(x: box.x, y: box.y, width: max(1, box.width), height: max(1, box.height)))
    }

    private func includeRadius(_ box: ImageRect, _ center: ImagePoint, _ radius: Double) -> ImageRect {
        let left = min(box.x, center.x - radius)
        let top = min(box.y, center.y - radius)
        let far = max(box.right, center.x + radius)
        let low = max(box.bottom, center.y + radius)
        return ImageRect(x: left, y: top, width: far - left, height: low - top)
    }
}

enum AnnotationGeometry {
    enum Handle: Hashable {
        case topLeft, topRight, bottomLeft, bottomRight
        case lineStart, lineEnd
        case rotate
    }

    static func isLine(_ annotation: Annotation) -> Bool {
        annotation.isLineKind
    }

    static func canResize(_ annotation: Annotation) -> Bool {
        guard !annotation.isFlattened else { return false }
        if annotation.isLineKind {
            return !annotation.hasLinePath
        }
        return annotation.isRectangleKind
    }

    /// Handle positions in canvas coordinates. The rotation handle sits above the top middle edge.
    static func handles(_ annotation: Annotation, scale: CGFloat) -> [(Handle, CGPoint)] {
        guard !annotation.isFlattened else { return [] }
        let transform = ContentTransform(annotation)
        var result: [(Handle, CGPoint)] = []
        if annotation.isLineKind, !annotation.hasLinePath {
            result.append((.lineStart, transform.forward(annotation.start.cgPoint)))
            result.append((.lineEnd, transform.forward(annotation.end.cgPoint)))
        } else if canResize(annotation) {
            let box = annotation.rect.cgRect
            result.append((.topLeft, transform.forward(CGPoint(x: box.minX, y: box.minY))))
            result.append((.topRight, transform.forward(CGPoint(x: box.maxX, y: box.minY))))
            result.append((.bottomLeft, transform.forward(CGPoint(x: box.minX, y: box.maxY))))
            result.append((.bottomRight, transform.forward(CGPoint(x: box.maxX, y: box.maxY))))
        }
        result.append((.rotate, rotationHandle(annotation, scale: scale)))
        return result
    }

    static func rotationHandle(_ annotation: Annotation, scale: CGFloat) -> CGPoint {
        let box = annotation.localBox
        let offset = 26 / max(scale, 0.01)
        return ContentTransform(annotation).forward(CGPoint(x: box.x + box.width / 2, y: box.y - offset))
    }

    /// The four corners of the unrotated box, in canvas coordinates.
    static func outline(_ annotation: Annotation) -> [CGPoint] {
        let box = annotation.localBox
        let transform = ContentTransform(annotation)
        return [CGPoint(x: box.x, y: box.y), CGPoint(x: box.right, y: box.y),
                CGPoint(x: box.right, y: box.bottom), CGPoint(x: box.x, y: box.bottom)]
            .map(transform.forward)
    }

    static func handle(at point: CGPoint, in annotation: Annotation, tolerance: CGFloat, scale: CGFloat) -> Handle? {
        handles(annotation, scale: scale).first { _, position in
            abs(position.x - point.x) <= tolerance && abs(position.y - point.y) <= tolerance
        }?.0
    }

    static func hit(_ annotation: Annotation, at point: CGPoint, tolerance: CGFloat) -> Bool {
        if annotation.isFlattened {
            return annotation.localBox.cgRect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
        let local = ContentTransform(annotation).inverse(point)
        switch AnnotationKind(rawValue: annotation.kind) {
        case .line?, .arrow?:
            let reach = max(tolerance, CGFloat(annotation.strokeWidth) / 2 + 2)
            let path = annotation.linePath.map(\.cgPoint)
            return zip(path, path.dropFirst()).contains { distance(local, from: $0, to: $1) <= reach }
        case .step?:
            let center = annotation.start.cgPoint
            return hypot(local.x - center.x, local.y - center.y) <= CGFloat(annotation.stepDiameter / 2) + tolerance
        case .callout?:
            let box = annotation.localBox.cgRect.insetBy(dx: -tolerance, dy: -tolerance)
            let anchor = annotation.start.cgPoint
            return box.contains(local) || hypot(local.x - anchor.x, local.y - anchor.y) <= tolerance
        default:
            return annotation.localBox.cgRect.insetBy(dx: -tolerance, dy: -tolerance).contains(local)
        }
    }

    /// Resizes a rectangle or line endpoint from a handle, keeping the opposite corner in place on the canvas.
    static func resize(_ annotation: Annotation, handle: Handle, to pointer: CGPoint) -> Annotation {
        let before = ContentTransform(annotation)
        let local = before.inverse(pointer)
        var result = annotation
        if annotation.isLineKind {
            let fixed: CGPoint
            if handle == .lineStart {
                fixed = annotation.end.cgPoint
                result.start = ImagePoint(point: local)
            } else {
                fixed = annotation.start.cgPoint
                result.end = ImagePoint(point: local)
            }
            return anchor(result, fixed: fixed, fixedBefore: before.forward(fixed))
        }

        let box = annotation.rect.cgRect
        let fixed: CGPoint
        switch handle {
        case .topLeft: fixed = CGPoint(x: box.maxX, y: box.maxY)
        case .topRight: fixed = CGPoint(x: box.minX, y: box.maxY)
        case .bottomLeft: fixed = CGPoint(x: box.maxX, y: box.minY)
        default: fixed = CGPoint(x: box.minX, y: box.minY)
        }
        let minX = min(fixed.x, local.x), maxX = max(fixed.x, local.x)
        let minY = min(fixed.y, local.y), maxY = max(fixed.y, local.y)
        result.start = ImagePoint(x: Double(minX), y: Double(minY))
        result.end = ImagePoint(x: Double(max(maxX, minX + 3)), y: Double(max(maxY, minY + 3)))
        return anchor(result, fixed: fixed, fixedBefore: before.forward(fixed))
    }

    /// Moves a resized mark so its fixed local point stays where it was on the canvas.
    private static func anchor(_ annotation: Annotation, fixed: CGPoint, fixedBefore: CGPoint) -> Annotation {
        let after = ContentTransform(annotation).forward(fixed)
        let dx = fixedBefore.x - after.x
        let dy = fixedBefore.y - after.y
        guard abs(dx) > 1e-9 || abs(dy) > 1e-9 else { return annotation }
        var moved = annotation
        moved.start = ImagePoint(x: annotation.start.x + Double(dx), y: annotation.start.y + Double(dy))
        moved.end = ImagePoint(x: annotation.end.x + Double(dx), y: annotation.end.y + Double(dy))
        return moved
    }

    /// Angle in degrees that the rotation handle points to, relative to the mark's pivot.
    static func rotation(for annotation: Annotation, pointer: CGPoint, start: CGPoint, startDegrees: Double,
                         snap: Bool) -> Double {
        let pivot = annotation.pivot.cgPoint
        let angle = atan2(pointer.y - pivot.y, pointer.x - pivot.x)
        let originAngle = atan2(start.y - pivot.y, start.x - pivot.x)
        var degrees = startDegrees + Double(angle - originAngle) * 180 / .pi
        if snap {
            degrees = (degrees / 15).rounded() * 15
        }
        return ContentTransform.normalize(degrees)
    }

    private static func distance(_ point: CGPoint, from a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - a.x, point.y - a.y) }
        let t = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared))
        return hypot(point.x - (a.x + t * dx), point.y - (a.y + t * dy))
    }
}

enum StepLabel {
    static func text(for number: Int, format: String) -> String {
        switch format {
        case "UpperLetters" where (1...26).contains(number):
            String(UnicodeScalar(64 + number)!)
        case "LowerLetters" where (1...26).contains(number):
            String(UnicodeScalar(96 + number)!)
        case "UpperRoman": roman(number)
        case "LowerRoman": roman(number).lowercased()
        default: "\(number)"
        }
    }

    private static func roman(_ number: Int) -> String {
        let values = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1]
        let symbols = ["M", "CM", "D", "CD", "C", "XC", "L", "XL", "X", "IX", "V", "IV", "I"]
        var remaining = number
        var result = ""
        for (value, symbol) in zip(values, symbols) {
            while remaining >= value {
                result += symbol
                remaining -= value
            }
        }
        return result.isEmpty ? "\(number)" : result
    }
}
