import AppKit
import SwiftUI

/// Routes trackpad scrolls, mouse wheels and middle-button drags over the stage to the canvas. SwiftUI doesn't
/// expose these events, so a local monitor sees them, as the right-click catcher does.
struct CanvasPointerInput: NSViewRepresentable {
    let canvas: CanvasViewState

    func makeNSView(context: Context) -> CanvasPointerView {
        CanvasPointerView(canvas: canvas)
    }

    func updateNSView(_ nsView: CanvasPointerView, context: Context) {
        nsView.canvas = canvas
    }

    static func dismantleNSView(_ nsView: CanvasPointerView, coordinator: ()) {
        nsView.removeMonitor()
    }
}

@MainActor
final class CanvasPointerView: NSView {
    var canvas: CanvasViewState
    private var monitor: Any?
    private var isMiddlePanning = false

    init(canvas: CanvasViewState) {
        self.canvas = canvas
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CanvasPointerView is created in code only.")
    }

    override var isFlipped: Bool { true }

    /// The view only observes events; hit tests fall through to the SwiftUI views above and below it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            removeMonitor()
        } else if monitor == nil {
            installMonitor()
        }
    }

    func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    private func installMonitor() {
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.scrollWheel, .otherMouseDown, .otherMouseDragged, .otherMouseUp]) { [weak self] event in
            self?.handle(event) ?? event
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === window else { return event }
        let point = convert(event.locationInWindow, from: nil)
        switch event.type {
        case .scrollWheel:
            guard bounds.contains(point), !isOverScrollView(event) else { return event }
            if event.hasPreciseScrollingDeltas {
                canvas.scrollPan(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
            } else if event.scrollingDeltaY != 0 {
                canvas.wheelZoom(notches: event.scrollingDeltaY, at: point)
            } else {
                return event
            }
            return nil
        case .otherMouseDown:
            guard event.buttonNumber == 2, bounds.contains(point), !isOverScrollView(event) else { return event }
            isMiddlePanning = true
            canvas.beginPan(at: point)
            return nil
        case .otherMouseDragged:
            guard isMiddlePanning else { return event }
            canvas.continuePan(to: point)
            return nil
        case .otherMouseUp:
            guard isMiddlePanning else { return event }
            isMiddlePanning = false
            canvas.endPan()
            return nil
        default:
            return event
        }
    }

    /// Scrolls over the options panel or other scroll views belong to them, not to the canvas.
    private func isOverScrollView(_ event: NSEvent) -> Bool {
        guard let frame = window?.contentView?.superview,
              var view = frame.hitTest(frame.convert(event.locationInWindow, from: nil)) else { return false }
        while true {
            if view is NSScrollView {
                return true
            }
            guard let parent = view.superview else { return false }
            view = parent
        }
    }
}
