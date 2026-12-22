import AppKit
import CoreGraphics
import Foundation
import Observation

/// Zoom and pan for the editor canvas, matching the Windows editor. The image fits the viewing area. Zoom springs
/// toward its target around a fixed anchor, and a drag or trackpad scroll pans, with inertia after a fast drag.
@MainActor
@Observable
final class CanvasViewState {
    static let presets = [25, 50, 75, 100, 150, 200, 400]

    /// What a pointer drag over the stage does. A drag that starts outside the image does nothing.
    enum Drag {
        case pointer, pan, ignored
    }

    struct LayoutInput: Equatable {
        let stage: CGSize
        let viewport: ImageRect
        let hasWindowShadow: Bool
    }

    private struct Anchor {
        let stage: CGPoint
        let document: CGPoint
    }

    private(set) var stage: CGSize = .zero
    /// The canvas extent in document pixels: the viewport plus the window shadow padding.
    private(set) var extent: CGRect = .zero
    private(set) var fitScale: CGFloat = 1
    private(set) var zoomFactor: CGFloat = 1
    /// The stage point where the extent's top-left corner lands.
    private(set) var offset: CGPoint = .zero
    private(set) var isSpaceHeld = false
    private(set) var isPanning = false

    @ObservationIgnored var drag: Drag?
    @ObservationIgnored private var laidOut = false
    @ObservationIgnored private var zoomTarget: CGFloat?
    @ObservationIgnored private var zoomAnchor: Anchor?
    @ObservationIgnored private var zoomVelocity: Double = 0
    @ObservationIgnored private var zoomLastTick = Date.now
    @ObservationIgnored private var zoomTask: Task<Void, Never>?
    @ObservationIgnored private var pinchMagnification: CGFloat = 1
    @ObservationIgnored private var panLast: CGPoint = .zero
    @ObservationIgnored private var panSample = Date.now
    @ObservationIgnored private var panMoved = Date.now
    @ObservationIgnored private var panVelocity: CGSize = .zero
    @ObservationIgnored private var panTask: Task<Void, Never>?

    /// Displayed scale: stage points per document pixel.
    var scale: CGFloat { fitScale * zoomFactor }

    var transform: CanvasTransform {
        CanvasTransform(scale: scale, offset: offset, origin: extent.origin)
    }

    var zoomPercent: Int { Int((scale * 100).rounded()) }

    /// The canvas extent in stage points.
    var stageExtent: CGRect { transform.stageRect(extent) }

    /// The recenter button shows once the image has moved entirely outside the viewing area, as on Windows.
    var canRecenter: Bool {
        guard laidOut else { return false }
        let area = CanvasLayout.viewingArea(stage: stage)
        let rect = stageExtent
        return rect.maxX <= area.minX || rect.minX >= area.maxX || rect.maxY <= area.minY || rect.minY >= area.maxY
    }

    func containsStagePoint(_ point: CGPoint) -> Bool {
        stageExtent.contains(point)
    }

    // MARK: Layout

    func updateLayout(_ input: LayoutInput) {
        let nextExtent = CanvasLayout.extent(of: input.viewport, hasWindowShadow: input.hasWindowShadow)
        let previousCenter = laidOut ? transform.documentPoint(viewingCenter) : nil
        stopZoomAnimation()
        stage = input.stage
        extent = nextExtent
        guard input.stage.width > 0, input.stage.height > 0, nextExtent.width > 0, nextExtent.height > 0 else {
            laidOut = false
            return
        }
        fitScale = CanvasLayout.fitScale(stage: input.stage, extent: nextExtent.size)
        let range = scaleRange
        zoomFactor = min(max(zoomFactor, range.lowerBound / fitScale), range.upperBound / fitScale)
        if let previousCenter {
            offset = CanvasTransform.offset(anchoring: previousCenter, at: viewingCenter,
                                            origin: extent.origin, scale: scale)
        } else {
            offset = centeredOffset(scale: scale)
        }
        laidOut = true
    }

    // MARK: Zoom

    func zoomIn() {
        zoom(by: 1.25)
    }

    func zoomOut() {
        zoom(by: 0.8)
    }

    /// Centres the image, then springs to fit it.
    func zoomToFit() {
        guard laidOut else { return }
        recenter()
        animateZoom(to: fitScale, anchor: viewingCenter)
    }

    /// `percent` is the displayed scale, so 100 is one stage point per document pixel.
    func setZoom(_ percent: Double) {
        guard laidOut, percent.isFinite, percent > 0 else { return }
        animateZoom(to: CGFloat(percent) / 100, anchor: viewingCenter)
    }

    /// A mouse wheel notch zooms by 1.2×, anchored at the pointer. A positive `notches` zooms in.
    func wheelZoom(notches: CGFloat, at point: CGPoint) {
        guard laidOut, notches.isFinite, notches != 0 else { return }
        let steps = min(max(Double(notches), -8), 8)
        stopPanInertia()
        animateZoom(to: (zoomTarget ?? scale) * CGFloat(pow(1.2, steps)), anchor: point)
    }

    /// Pinch zoom follows the fingers directly, without the spring.
    func pinchChanged(magnification: CGFloat, at point: CGPoint) {
        guard laidOut, magnification > 0, pinchMagnification > 0 else { return }
        let factor = magnification / pinchMagnification
        pinchMagnification = magnification
        stopZoomAnimation()
        let anchor = Anchor(stage: point, document: transform.documentPoint(point))
        applyScale(clampScale(scale * factor), keeping: anchor)
    }

    func pinchEnded() {
        pinchMagnification = 1
    }

    /// Centres the image at its current zoom.
    func recenter() {
        guard laidOut else { return }
        stopPanInertia()
        stopZoomAnimation()
        offset = centeredOffset(scale: scale)
    }

    // MARK: Pan

    func setSpaceHeld(_ held: Bool) {
        isSpaceHeld = held
    }

    func beginPan(at point: CGPoint) {
        stopZoomAnimation()
        stopPanInertia()
        isPanning = true
        panLast = point
        panSample = .now
        panMoved = panSample
    }

    func continuePan(to point: CGPoint) {
        guard isPanning else { return }
        let dx = point.x - panLast.x
        let dy = point.y - panLast.y
        let now = Date.now
        let elapsed = CGFloat(max(1, now.timeIntervalSince(panSample) * 1000))
        panLast = point
        panSample = now
        guard dx != 0 || dy != 0 else { return }
        offset.x += dx
        offset.y += dy
        panMoved = now
        panVelocity = CGSize(width: min(max(dx / elapsed, -0.9), 0.9), height: min(max(dy / elapsed, -0.9), 0.9))
    }

    /// Ends a drag. A fast release keeps moving and slows down, as on Windows.
    func endPan() {
        isPanning = false
        let now = Date.now
        let speed = hypot(panVelocity.width, panVelocity.height)
        if now.timeIntervalSince(panMoved) * 1000 < 65, speed > 0.12, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panSample = now
            startPanInertia()
        }
    }

    /// Trackpad two-finger scrolling pans by its delta.
    func scrollPan(by delta: CGSize) {
        guard laidOut else { return }
        stopZoomAnimation()
        stopPanInertia()
        offset.x += delta.width
        offset.y += delta.height
    }

    // MARK: Internals

    private var scaleRange: ClosedRange<CGFloat> {
        CanvasLayout.scaleRange(fit: fitScale)
    }

    private var viewingCenter: CGPoint {
        let area = CanvasLayout.viewingArea(stage: stage)
        return CGPoint(x: area.midX, y: area.midY)
    }

    private func clampScale(_ value: CGFloat) -> CGFloat {
        min(max(value, scaleRange.lowerBound), scaleRange.upperBound)
    }

    private func centeredOffset(scale: CGFloat) -> CGPoint {
        let area = CanvasLayout.viewingArea(stage: stage)
        return CGPoint(x: area.minX + (area.width - extent.width * scale) / 2,
                       y: area.minY + (area.height - extent.height * scale) / 2)
    }

    private func zoom(by factor: CGFloat) {
        guard laidOut else { return }
        animateZoom(to: (zoomTarget ?? scale) * factor, anchor: viewingCenter)
    }

    private func animateZoom(to target: CGFloat, anchor: CGPoint) {
        guard laidOut, target.isFinite else { return }
        stopPanInertia()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stopZoomAnimation()
            applyScale(clampScale(target), keeping: Anchor(stage: anchor, document: transform.documentPoint(anchor)))
            return
        }
        zoomAnchor = Anchor(stage: anchor, document: transform.documentPoint(anchor))
        zoomTarget = clampScale(target)
        guard zoomTask == nil else { return }
        zoomVelocity = 0
        zoomLastTick = .now
        zoomTask = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(16))
                guard let self, !Task.isCancelled else { return }
                if !self.advanceZoom(at: .now) {
                    self.zoomTask = nil
                    return
                }
            }
        }
    }

    /// One frame of the zoom spring: a damped spring on log scale, as on Windows (frequency 18, damping 0.85).
    private func advanceZoom(at now: Date) -> Bool {
        guard let target = zoomTarget, let anchor = zoomAnchor else { return false }
        let elapsed = min(max(now.timeIntervalSince(zoomLastTick), 0.001), 0.04)
        zoomLastTick = now
        let frequency = 18.0
        let damping = 0.85
        let currentLog = log(Double(scale))
        let targetLog = log(Double(target))
        zoomVelocity += (frequency * frequency * (targetLog - currentLog)
            - 2 * damping * frequency * zoomVelocity) * elapsed
        var next = clampScale(CGFloat(exp(currentLog + zoomVelocity * elapsed)))
        let settled = abs(targetLog - log(Double(next))) < 0.001 && abs(zoomVelocity) < 0.02
        if settled {
            next = target
        }
        applyScale(next, keeping: anchor)
        if settled {
            stopZoomAnimation()
            return false
        }
        return true
    }

    private func applyScale(_ next: CGFloat, keeping anchor: Anchor) {
        zoomFactor = next / fitScale
        offset = CanvasTransform.offset(anchoring: anchor.document, at: anchor.stage,
                                        origin: extent.origin, scale: scale)
    }

    private func stopZoomAnimation() {
        zoomTask?.cancel()
        zoomTask = nil
        zoomTarget = nil
        zoomAnchor = nil
        zoomVelocity = 0
    }

    private func startPanInertia() {
        panTask?.cancel()
        panTask = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(16))
                guard let self, !Task.isCancelled else { return }
                if !self.advancePanInertia(at: .now) {
                    self.panTask = nil
                    return
                }
            }
        }
    }

    /// Moves by the velocity for the elapsed time, then decays it by exp(-elapsed / 60 ms).
    private func advancePanInertia(at now: Date) -> Bool {
        let elapsed = CGFloat(min(max(now.timeIntervalSince(panSample) * 1000, 1), 50))
        panSample = now
        offset.x += panVelocity.width * elapsed
        offset.y += panVelocity.height * elapsed
        let decay = CGFloat(exp(-Double(elapsed) / 60))
        panVelocity = CGSize(width: panVelocity.width * decay, height: panVelocity.height * decay)
        if hypot(panVelocity.width, panVelocity.height) < 0.08 {
            panVelocity = .zero
            return false
        }
        return true
    }

    private func stopPanInertia() {
        panTask?.cancel()
        panTask = nil
        panVelocity = .zero
    }
}
