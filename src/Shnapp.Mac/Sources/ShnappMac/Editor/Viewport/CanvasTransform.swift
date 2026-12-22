import CoreGraphics
import SwiftUI

/// Maps document pixels to stage points. The stage is the editor canvas's local space, in points.
struct CanvasTransform: Equatable {
    /// Stage points per document pixel: the fit scale times the zoom factor.
    var scale: CGFloat
    /// The stage point where `origin` lands.
    var offset: CGPoint
    /// The document point at the top-left of the canvas extent: the viewport less the window shadow padding.
    var origin: CGPoint

    func stagePoint(_ document: CGPoint) -> CGPoint {
        CGPoint(x: offset.x + (document.x - origin.x) * scale, y: offset.y + (document.y - origin.y) * scale)
    }

    func documentPoint(_ stage: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + (stage.x - offset.x) / scale, y: origin.y + (stage.y - offset.y) / scale)
    }

    func stageRect(_ document: CGRect) -> CGRect {
        CGRect(origin: stagePoint(document.origin),
               size: CGSize(width: document.width * scale, height: document.height * scale))
    }

    /// The offset that keeps `document` under `stage` at `scale`.
    static func offset(anchoring document: CGPoint, at stage: CGPoint, origin: CGPoint, scale: CGFloat) -> CGPoint {
        CGPoint(x: stage.x - (document.x - origin.x) * scale, y: stage.y - (document.y - origin.y) * scale)
    }

    /// Makes drawing in document pixels land on the stage. Pointer mapping uses the same numbers.
    func apply(to context: inout GraphicsContext) {
        context.translateBy(x: offset.x, y: offset.y)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -origin.x, y: -origin.y)
    }
}

/// Canvas geometry, following the Windows editor's constants and formulas.
enum CanvasLayout {
    /// The unobstructed area under the translucent title bar, the options panel and the footer.
    static let horizontalInset: CGFloat = 24
    static let topInset: CGFloat = 48
    static let bottomInset: CGFloat = 36

    /// The margin a window shadow adds, as Core exports it: 64 × 72 px, with the content 32 px in from the left and top.
    static let shadowLeft: CGFloat = 32
    static let shadowTop: CGFloat = 32
    static let shadowRight: CGFloat = 32
    static let shadowBottom: CGFloat = 40

    static func viewingArea(stage: CGSize) -> CGRect {
        let width = max(1, stage.width.isFinite ? stage.width : 1)
        let height = max(1, stage.height.isFinite ? stage.height : 1)
        let horizontal = min(horizontalInset, (width - 1) / 2)
        let top = min(topInset, max(0, height - bottomInset - 1))
        let bottom = min(bottomInset, max(0, height - top - 1))
        return CGRect(x: horizontal, y: top, width: width - 2 * horizontal, height: height - top - bottom)
    }

    /// The canvas extent in document pixels: the viewport, plus the shadow padding when the window shadow is on.
    static func extent(of viewport: ImageRect, hasWindowShadow: Bool) -> CGRect {
        let left = hasWindowShadow ? shadowLeft : 0
        let top = hasWindowShadow ? shadowTop : 0
        let right = hasWindowShadow ? shadowRight : 0
        let bottom = hasWindowShadow ? shadowBottom : 0
        return CGRect(x: viewport.x - Double(left), y: viewport.y - Double(top),
                      width: viewport.width + Double(left + right), height: viewport.height + Double(top + bottom))
    }

    static func fitScale(stage: CGSize, extent: CGSize) -> CGFloat {
        guard extent.width > 0, extent.height > 0 else { return 1 }
        let area = viewingArea(stage: stage)
        return max(0.01, min(1, area.width / extent.width, area.height / extent.height))
    }

    /// Zoom bounds in stage points per document pixel, for a given fit scale.
    static func scaleRange(fit: CGFloat) -> ClosedRange<CGFloat> {
        max(0.005, min(0.1, fit * 0.2))...max(8, fit * 16)
    }
}
