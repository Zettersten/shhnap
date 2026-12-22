import AppKit
import SwiftUI

/// Watches the mouse Back and Forward buttons (buttons 3 and 4) while this window is the event's window.
struct LibraryMouseNavigation: NSViewRepresentable {
    let onBack: @MainActor () -> Void
    let onForward: @MainActor () -> Void

    func makeNSView(context: Context) -> LibraryMouseNavigationView {
        LibraryMouseNavigationView(onBack: onBack, onForward: onForward)
    }

    func updateNSView(_ view: LibraryMouseNavigationView, context: Context) {
        view.onBack = onBack
        view.onForward = onForward
    }
}

@MainActor
final class LibraryMouseNavigationView: NSView {
    var onBack: (@MainActor () -> Void)?
    var onForward: (@MainActor () -> Void)?
    private var monitor: Any?

    init(onBack: @escaping @MainActor () -> Void, onForward: @escaping @MainActor () -> Void) {
        self.onBack = onBack
        self.onForward = onForward
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return handled ? nil : event
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === window else { return false }
        switch event.buttonNumber {
        case 3:
            onBack?()
            return true
        case 4:
            onForward?()
            return true
        default:
            return false
        }
    }
}
