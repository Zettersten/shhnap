import AppKit
import Observation
import SwiftUI

enum CaptureMode {
    case region, window, display
}

struct SelectedArea {
    let screenIndex: Int
    /// Points within that screen, top-left origin.
    let rect: CGRect
    /// Set for window picks.
    var windowID: CGWindowID? = nil
}

@MainActor
@Observable
final class SelectionState {
    let mode: CaptureMode
    let screens: [NSScreen]
    let frozen: [CGImage]
    let windows: [PickableWindow]
    /// The shortcut that started this selection, shown in the mode indicator.
    let shortcut: String
    private(set) var activeScreen = 0
    private(set) var pointer: CGPoint = .zero
    private(set) var dragStart: CGPoint?
    private(set) var dragCurrent: CGPoint?
    private(set) var hoveredWindow: PickableWindow?
    /// Shift held while drawing: the region is a square.
    private(set) var isConstrainedToSquare = false
    /// Set once the pointer moves or a drag starts, which fades the mode indicator.
    private(set) var hasInteracted = false
    /// When the pulse around the current target began. A new target starts a new pulse.
    private(set) var pulseStartedAt = Date()
    private var anchor: CGPoint?
    var onFinish: ((SelectedArea?) -> Void)?

    init(mode: CaptureMode, screens: [NSScreen], frozen: [CGImage], windows: [PickableWindow], shortcut: String) {
        self.mode = mode
        self.screens = screens
        self.frozen = frozen
        self.windows = windows
        self.shortcut = shortcut
        let mouse = NSEvent.mouseLocation
        if let index = screens.firstIndex(where: { $0.frame.contains(mouse) }) {
            activeScreen = index
            pointer = CGPoint(x: mouse.x - screens[index].frame.minX,
                              y: screens[index].frame.maxY - mouse.y)
            anchor = pointer
        }
        refreshHover()
    }

    /// Top-left of a screen in global display coordinates, which is where CoreGraphics window frames are measured.
    func origin(of index: Int) -> CGPoint {
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        return CGPoint(x: screens[index].frame.minX, y: primaryTop - screens[index].frame.maxY)
    }

    var modeTitle: String {
        switch mode {
        case .region: "Region"
        case .window: "Window"
        case .display: "Full screen"
        }
    }

    /// Identifies the target under the pointer. A new value replays the pulse around it.
    var pulseKey: Int? {
        switch mode {
        case .region: nil
        case .window: hoveredWindow.map { Int($0.id) }
        case .display: activeScreen
        }
    }

    /// Pixel size of a rectangle on a screen, so the readout matches the saved image on Retina displays.
    func pixelSize(of rect: CGRect, screen index: Int) -> (width: Int, height: Int) {
        let scale = screens[index].backingScaleFactor
        return (Int((rect.width * scale).rounded()), Int((rect.height * scale).rounded()))
    }

    func hover(screen index: Int, at location: CGPoint) {
        activeScreen = index
        pointer = location
        if let anchor {
            if hypot(location.x - anchor.x, location.y - anchor.y) > 6 {
                hasInteracted = true
            }
        } else {
            anchor = location
        }
        isConstrainedToSquare = NSEvent.modifierFlags.contains(.shift)
        refreshHover()
        NSCursor.crosshair.set()
    }

    func dragChanged(screen index: Int, start: CGPoint, current: CGPoint) {
        guard mode == .region else { return }
        activeScreen = index
        if dragStart == nil {
            dragStart = start
        }
        dragCurrent = current
        pointer = current
        isConstrainedToSquare = NSEvent.modifierFlags.contains(.shift)
        hasInteracted = true
    }

    func dragEnded(screen index: Int, at location: CGPoint) {
        switch mode {
        case .region:
            guard let start = dragStart else { return }
            let rect = Self.selection(from: start, to: location, within: screenBounds(index),
                                      square: NSEvent.modifierFlags.contains(.shift))
            finish(rect.width >= 4 && rect.height >= 4 ? SelectedArea(screenIndex: index, rect: rect) : nil)
        case .window:
            guard let hovered = hoveredWindow else { return }
            let local = hovered.frame.offsetBy(dx: -origin(of: index).x, dy: -origin(of: index).y)
            let clipped = local.intersection(screenBounds(index))
            finish(clipped.isNull ? nil : SelectedArea(screenIndex: index, rect: clipped, windowID: hovered.id))
        case .display:
            break
        }
    }

    func cancel() {
        finish(nil)
    }

    /// Confirms the full-screen preview once its pulse has played. Clicks do not confirm it.
    func confirmFullScreen() {
        guard mode == .display else { return }
        finish(SelectedArea(screenIndex: activeScreen, rect: screenBounds(activeScreen)))
    }

    /// The area being dragged, the window under the pointer, or the whole display, in active-screen points.
    var highlight: CGRect? {
        switch mode {
        case .region:
            guard let start = dragStart, let current = dragCurrent else { return nil }
            return Self.selection(from: start, to: current, within: screenBounds(activeScreen),
                                  square: isConstrainedToSquare)
        case .window:
            guard let hovered = hoveredWindow else { return nil }
            let local = hovered.frame.offsetBy(dx: -origin(of: activeScreen).x, dy: -origin(of: activeScreen).y)
            let clipped = local.intersection(screenBounds(activeScreen))
            return clipped.isNull ? nil : clipped
        case .display:
            return screenBounds(activeScreen)
        }
    }

    private func screenBounds(_ index: Int) -> CGRect {
        CGRect(origin: .zero, size: screens[index].frame.size)
    }

    private func refreshHover() {
        guard mode == .window else { return }
        let global = CGPoint(x: origin(of: activeScreen).x + pointer.x, y: origin(of: activeScreen).y + pointer.y)
        let next = windows.first { $0.frame.contains(global) }
        if next?.id != hoveredWindow?.id {
            pulseStartedAt = Date()
        }
        hoveredWindow = next
    }

    private func finish(_ result: SelectedArea?) {
        let handler = onFinish
        onFinish = nil
        handler?(result)
    }

    private static func selection(from a: CGPoint, to b: CGPoint, within bounds: CGRect, square: Bool) -> CGRect {
        var end = b
        if square {
            let side = min(abs(end.x - a.x), abs(end.y - a.y))
            end = CGPoint(x: a.x + (end.x < a.x ? -side : side), y: a.y + (end.y < a.y ? -side : side))
        }
        let rect = CGRect(x: min(a.x, end.x), y: min(a.y, end.y), width: abs(a.x - end.x), height: abs(a.y - end.y))
        return rect.intersection(bounds)
    }
}

final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

struct SelectionSurface: View {
    let state: SelectionState
    let index: Int

    private var isActive: Bool { state.activeScreen == index }

    var body: some View {
        let hole = isActive ? state.highlight : nil
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                draw(&context, size: size, hole: hole)
            }
            if let hole, isActive, state.pulseKey != nil {
                CapturePulse(rect: hole, startedAt: state.pulseStartedAt)
            }
            if let hole, isActive, state.mode != .display {
                readout(for: hole)
            }
            if isActive {
                modeIndicator
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active(let location) = phase {
                state.hover(screen: index, at: location)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    state.dragChanged(screen: index, start: value.startLocation, current: value.location)
                }
                .onEnded { value in
                    state.dragEnded(screen: index, at: value.location)
                })
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, hole: CGRect?) {
        let frame = CGRect(origin: .zero, size: size)
        let image = Image(decorative: state.frozen[index], scale: 1)
        context.draw(image, in: frame)
        context.fill(Path(frame), with: .color(ShnappColor.captureMask))
        guard isActive else { return }

        if state.mode == .region {
            drawGuides(&context, size: size, through: state.pointer)
        }
        guard let hole else { return }

        // The selection keeps the frozen pixels, undimmed.
        context.drawLayer { layer in
            layer.clip(to: Path(hole))
            layer.draw(image, in: frame)
        }
        if state.mode == .region {
            context.stroke(Path(hole.insetBy(dx: 0.5, dy: 0.5)),
                           with: .color(ShnappColor.captureSelection), lineWidth: 1)
            for corner in [CGPoint(x: hole.minX, y: hole.minY), CGPoint(x: hole.maxX, y: hole.minY),
                           CGPoint(x: hole.minX, y: hole.maxY), CGPoint(x: hole.maxX, y: hole.maxY)] {
                let dot = CGRect(x: corner.x - 4, y: corner.y - 4, width: 8, height: 8)
                context.fill(Path(ellipseIn: dot), with: .color(ShnappColor.captureHandle))
                context.stroke(Path(ellipseIn: dot.insetBy(dx: -0.5, dy: -0.5)),
                               with: .color(ShnappColor.captureSelection), lineWidth: 1)
            }
        } else {
            context.stroke(Path(hole.insetBy(dx: 1, dy: 1)),
                           with: .color(ShnappColor.selectionStroke), lineWidth: 2)
        }
    }

    /// Thin crosshair lines through the pointer, so the drawing position reads at a glance.
    private func drawGuides(_ context: inout GraphicsContext, size: CGSize, through point: CGPoint) {
        var guides = Path()
        guides.move(to: CGPoint(x: 0, y: point.y + 0.5))
        guides.addLine(to: CGPoint(x: size.width, y: point.y + 0.5))
        guides.move(to: CGPoint(x: point.x + 0.5, y: 0))
        guides.addLine(to: CGPoint(x: point.x + 0.5, y: size.height))
        context.stroke(guides, with: .color(ShnappColor.captureSelection.opacity(0.5)), lineWidth: 1)
    }

    private func readout(for hole: CGRect) -> some View {
        let pixels = state.pixelSize(of: hole, screen: index)
        let offset = Self.readoutOrigin(for: hole, bounds: state.screens[index].frame.size)
        return Text("\(pixels.width) × \(pixels.height)")
            .font(ShnappFont.mono)
            .foregroundStyle(ShnappColor.captureDimensionText)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .shnappGlass(in: Capsule(), tint: ShnappColor.captureDimensionBackground,
                         fallback: ShnappColor.captureDimensionBackground)
            .offset(x: offset.x, y: offset.y)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
    }

    /// Places the readout below the selection, or above or inside it when it would fall off the display.
    private static func readoutOrigin(for hole: CGRect, bounds: CGSize) -> CGPoint {
        let margin: CGFloat = 8
        let estimatedWidth: CGFloat = 104
        let estimatedHeight: CGFloat = 22
        let x = min(max(hole.minX, margin), bounds.width - estimatedWidth - margin)
        var y = hole.maxY + margin
        if y + estimatedHeight > bounds.height - margin {
            y = hole.minY - margin - estimatedHeight
        }
        if y < margin {
            y = hole.minY + margin
        }
        return CGPoint(x: x, y: y)
    }

    private var modeIndicator: some View {
        VStack(spacing: 2) {
            Text(state.modeTitle)
                .font(ShnappFont.label)
            Text("\(state.shortcut) · Esc cancels")
                .font(ShnappFont.bodySmall)
                .opacity(0.72)
        }
        .foregroundStyle(ShnappColor.captureDimensionText)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .shnappGlass(in: Capsule(), tint: ShnappColor.captureDimensionBackground,
                     fallback: ShnappColor.captureDimensionBackground)
        .opacity(state.hasInteracted ? 0 : 1)
        .animation(ShnappMotion.fast, value: state.hasInteracted)
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 48)
    }
}

/// Plays one outward ring around the target when it changes. Reduce Motion keeps only the static outline.
private struct CapturePulse: View {
    let rect: CGRect
    let startedAt: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let duration: TimeInterval = 0.24

    var body: some View {
        if !reduceMotion {
            TimelineView(.animation) { context in
                let elapsed = min(max(context.date.timeIntervalSince(startedAt) / Self.duration, 0), 1)
                CapturePulseRing(rect: rect, progress: CGFloat(1 - pow(1 - elapsed, 2)))
            }
        }
    }
}

/// The ring at one point in its pulse: 0 sits on the target's edge, 1 has grown out and faded.
struct CapturePulseRing: View {
    let rect: CGRect
    let progress: CGFloat

    var body: some View {
        let grow = 12 * progress
        Rectangle()
            .strokeBorder(ShnappColor.captureSelection, lineWidth: 2)
            .frame(width: rect.width + grow * 2, height: rect.height + grow * 2)
            .opacity(Double(1 - progress))
            .offset(x: rect.minX - grow, y: rect.minY - grow)
            .allowsHitTesting(false)
    }
}

@MainActor
final class CaptureCoordinator {
    static let shared = CaptureCoordinator()

    struct PickedArea {
        let screen: NSScreen
        let area: SelectedArea
        let frozen: CGImage
    }

    private var isCapturing = false
    private var panels: [SelectionPanel] = []
    private var keyMonitor: Any?

    func start(_ mode: CaptureMode) {
        guard !isCapturing else { return }
        guard ScreenCapture.hasPermission else {
            ScreenCapture.requestPermission()
            LibraryStore.shared.errorMessage = CaptureError.permissionDenied.errorDescription
            NSApp.activate()
            return
        }
        isCapturing = true
        Task {
            defer { isCapturing = false }
            do {
                try await run(mode)
            } catch {
                LibraryStore.shared.errorMessage = error.localizedDescription
            }
        }
    }

    private func run(_ mode: CaptureMode) async throws {
        if mode == .display {
            let screen = Self.screenUnderPointer()
            let image = try await ScreenCapture.captureScreen(screen)
            guard await previewFullScreen(screen, image: image) else { return }
            try await finish(image, kind: "FullScreen")
            return
        }

        guard let picked = try await pick(mode, shortcut: HotKeys.shortcut(for: mode)),
              let image = crop(picked.frozen, to: picked.area.rect, screen: picked.screen) else {
            return
        }
        try await finish(image, kind: mode == .window ? "Window" : "Region")
    }

    /// Shows the frozen-screen picker for recording. Returns nil if the user cancels or a capture is already running.
    func pickArea(_ mode: CaptureMode, shortcut: String) async throws -> PickedArea? {
        guard !isCapturing else { return nil }
        isCapturing = true
        defer { isCapturing = false }
        return try await pick(mode, shortcut: shortcut)
    }

    private func pick(_ mode: CaptureMode, shortcut: String) async throws -> PickedArea? {
        let screens = NSScreen.screens
        var frozen: [CGImage] = []
        for screen in screens {
            frozen.append(try await ScreenCapture.captureScreen(screen))
        }
        let windows = mode == .window ? ScreenCapture.onScreenWindows() : []
        guard let area = await select(mode: mode, screens: screens, frozen: frozen, windows: windows,
                                      shortcut: shortcut) else {
            return nil
        }
        return PickedArea(screen: screens[area.screenIndex], area: area, frozen: frozen[area.screenIndex])
    }

    private func select(mode: CaptureMode, screens: [NSScreen], frozen: [CGImage],
                        windows: [PickableWindow], shortcut: String) async -> SelectedArea? {
        await withCheckedContinuation { continuation in
            let state = SelectionState(mode: mode, screens: screens, frozen: frozen, windows: windows,
                                       shortcut: shortcut)
            state.onFinish = { [weak self] result in
                self?.tearDown()
                continuation.resume(returning: result)
            }
            present(state)
        }
    }

    /// Shows the captured display with a pulsing border before it is saved, as the Windows app does. Esc cancels.
    private func previewFullScreen(_ screen: NSScreen, image: CGImage) async -> Bool {
        await withCheckedContinuation { continuation in
            let state = SelectionState(mode: .display, screens: [screen], frozen: [image], windows: [],
                                       shortcut: HotKeys.shortcut(for: .display))
            state.onFinish = { [weak self] result in
                self?.tearDown()
                continuation.resume(returning: result != nil)
            }
            present(state)
            Task {
                try? await Task.sleep(for: .milliseconds(360))
                state.confirmFullScreen()
            }
        }
    }

    private func present(_ state: SelectionState) {
        for (index, screen) in state.screens.enumerated() {
            let panel = SelectionPanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.isOpaque = true
            panel.backgroundColor = .black
            panel.hasShadow = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.contentView = NSHostingView(rootView: SelectionSurface(state: state, index: index))
            panel.setFrame(screen.frame, display: true)
            panel.makeKeyAndOrderFront(nil)
            panels.append(panel)
        }
        NSApp.activate()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                state.cancel()
                return nil
            }
            return event
        }
    }

    private func tearDown() {
        for panel in panels {
            panel.orderOut(nil)
        }
        panels.removeAll()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
        NSCursor.arrow.set()
    }

    private func crop(_ image: CGImage, to rect: CGRect, screen: NSScreen) -> CGImage? {
        let scale = CGFloat(image.width) / screen.frame.width
        let pixels = CGRect(x: rect.minX * scale, y: rect.minY * scale,
                            width: rect.width * scale, height: rect.height * scale)
            .integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return image.cropping(to: pixels)
    }

    private func finish(_ image: CGImage, kind: String) async throws {
        let document = try await LibraryStore.shared.create(image: image, captureKind: kind)
        if SettingsStore.current.autoCopy {
            let copied = document.hasWindowShadow ? (EditorExport.withWindowShadow(image) ?? image) : image
            EditorExport.copyToPasteboard(copied)
        }
        await EditorWindowController.shared.open(id: document.id)
    }

    private static func screenUnderPointer() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
}
