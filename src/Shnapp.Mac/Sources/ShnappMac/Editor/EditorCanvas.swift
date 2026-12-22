import AppKit
import SwiftUI

struct CanvasArea: View {
    let model: EditorModel
    @FocusState private var canvasFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            if model.showGallery {
                RecentShnappsStrip(model: model)
                Rectangle()
                    .fill(ShnappColor.divider)
                    .frame(width: 1)
            }
            stage
        }
        .background(ShnappColor.surfaceMuted)
    }

    /// The stage fills the window. The image is fitted into the viewing area, and zoom and pan move it from there.
    private var stage: some View {
        GeometryReader { proxy in
            let canvas = model.canvasView
            let view = model.viewport
            let transform = canvas.transform
            let extent = canvas.stageExtent

            ZStack(alignment: .topLeading) {
                CanvasCheckerboard()

                documentCanvas(view: view, extent: extent, transform: transform)

                Rectangle()
                    .strokeBorder(ShnappColor.borderStrong, lineWidth: 1)
                    .frame(width: extent.width, height: extent.height)
                    .offset(x: extent.minX, y: extent.minY)
                    .allowsHitTesting(false)

                pointerSurface

                if let id = model.editingTextID {
                    TextOverlay(model: model, id: id, transform: transform, stage: proxy.size)
                } else if let pending = model.pendingCallout {
                    TextOverlay(model: model, id: pending.id, transform: transform, stage: proxy.size, pending: pending)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .clipped()
            .background(CanvasPointerInput(canvas: canvas))
            .onChange(of: CanvasViewState.LayoutInput(stage: proxy.size, viewport: view,
                                                      hasWindowShadow: model.document.hasWindowShadow),
                      initial: true) { _, input in
                canvas.updateLayout(input)
            }
        }
    }

    private func documentCanvas(view: ImageRect, extent: CGRect, transform: CanvasTransform) -> some View {
        Canvas { context, _ in
            let scale = transform.scale
            if model.document.hasWindowShadow {
                let viewport = transform.stageRect(view.cgRect)
                context.drawLayer { layer in
                    layer.clip(to: Path(extent))
                    layer.addFilter(.blur(radius: 12 * scale))
                    layer.fill(Path(viewport.offsetBy(dx: 0, dy: 8 * scale)),
                               with: .color(.black.opacity(86.0 / 255)))
                }
            }
            transform.apply(to: &context)
            context.drawLayer { layer in
                layer.clip(to: Path(view.cgRect))
                AnnotationPainter.paintDocument(model.document, environment: model.environment,
                                                skipping: model.editingTextID ?? model.pendingCallout?.id,
                                                into: &layer)
                if let draft = model.draft {
                    AnnotationPainter.paint(draft, backdrop: DocumentEdits.orderedAnnotations(model.document),
                                            environment: model.environment, into: &layer)
                }
                if let pending = model.pendingCallout {
                    let anchor = pending.start.cgPoint
                    let radius = 10 / scale
                    layer.fill(Path(ellipseIn: CGRect(x: anchor.x - radius, y: anchor.y - radius,
                                                      width: radius * 2, height: radius * 2)),
                               with: .color(Color(argb: pending.strokeArgb)))
                }
            }
            SelectionOverlay.paint(model, scale: scale, into: &context)
            if let marquee = model.marquee {
                context.stroke(Path(marquee.cgRect), with: .color(ShnappColor.primary),
                               style: StrokeStyle(lineWidth: 1 / scale, dash: [4 / scale, 3 / scale]))
            }
            if model.tool == .crop {
                CropOverlay.paint(model.cropDraft, view: view, scale: scale, into: &context)
            }
        }
        .allowsHitTesting(false)
    }

    /// Covers the whole stage, so a drag or a double-click that starts over the padding still reaches the canvas.
    /// Edits only start inside the image; a drag elsewhere pans only while Space is held.
    private var pointerSurface: some View {
        let canvas = model.canvasView
        return Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        dragChanged(value)
                    }
                    .onEnded { value in
                        dragEnded(value)
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        canvas.pinchChanged(magnification: value.magnification, at: value.startLocation)
                    }
                    .onEnded { _ in
                        canvas.pinchEnded()
                    }
            )
            .simultaneousGesture(
                SpatialTapGesture(count: 2)
                    .onEnded { value in
                        guard canvas.containsStagePoint(value.location) else { return }
                        model.beginEditingText(at: canvas.transform.documentPoint(value.location),
                                               tolerance: 8 / canvas.scale)
                    })
            .overlay {
                RightClickCatcher(accepts: { canvas.containsStagePoint($0) }) { point, event, catcher in
                    let transform = canvas.transform
                    let entries = model.contextMenuEntries(at: transform.documentPoint(point),
                                                           tolerance: 8 / transform.scale)
                    ContextMenuPresenter.present(entries, event: event, in: catcher)
                }
            }
            .focusable()
            .focused($canvasFocused)
            .focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat, .up]) { press in
                handleKey(press)
            }
            .pointerStyle(canvas.isSpaceHeld ? (canvas.isPanning ? PointerStyle.grabActive : PointerStyle.grabIdle) : nil)
            .onAppear { canvasFocused = true }
            .onChange(of: canvasFocused) { _, focused in
                if !focused {
                    canvas.setSpaceHeld(false)
                }
            }
            .onChange(of: model.editingTextID) { _, id in
                if id == nil { canvasFocused = true }
            }
            .onChange(of: model.pendingCallout == nil) { _, isNil in
                if isNil { canvasFocused = true }
            }
    }

    private func dragChanged(_ value: DragGesture.Value) {
        let canvas = model.canvasView
        if canvas.drag == nil {
            if canvas.isSpaceHeld {
                canvas.drag = .pan
                canvas.beginPan(at: value.startLocation)
            } else if canvas.containsStagePoint(value.startLocation) {
                canvas.drag = .pointer
                canvasFocused = true
                let transform = canvas.transform
                model.pointerDown(at: transform.documentPoint(value.startLocation),
                                  tolerance: 8 / transform.scale, scale: transform.scale)
            } else {
                canvas.drag = .ignored
            }
        }
        switch canvas.drag {
        case .pan?:
            canvas.continuePan(to: value.location)
        case .pointer?:
            model.pointerDrag(to: canvas.transform.documentPoint(value.location))
        case .ignored?, nil:
            break
        }
    }

    private func dragEnded(_ value: DragGesture.Value) {
        let canvas = model.canvasView
        switch canvas.drag {
        case .pan?:
            canvas.endPan()
        case .pointer?:
            model.pointerUp(at: canvas.transform.documentPoint(value.location))
        case .ignored?, nil:
            break
        }
        canvas.drag = nil
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let editing = model.editingTextID != nil || model.pendingCallout != nil
        if press.key == .space {
            if press.phase == .up {
                model.canvasView.setSpaceHeld(false)
                return .handled
            }
            guard !editing else { return .ignored }
            model.canvasView.setSpaceHeld(true)
            return .handled
        }
        guard press.phase != .up else { return .ignored }
        let key = press.characters.lowercased()
        let command = press.modifiers.contains(.command)
        let shift = press.modifiers.contains(.shift)
        let control = press.modifiers.contains(.control)
        let option = press.modifiers.contains(.option)

        if editing {
            return .ignored
        }
        if control && !command && !option {
            if key == "]" {
                model.bringToFront()
                return .handled
            }
            if key == "[" {
                model.sendToBack()
                return .handled
            }
            return .ignored
        }
        if command && !control && !option {
            switch key {
            case "a": model.selectAll()
            case "d": model.duplicateSelection()
            case "v": model.paste()
            case "c":
                model.copyImage()
            default: return .ignored
            }
            return .handled
        }
        if command || control || option {
            return .ignored
        }

        let step: CGFloat = shift ? 10 : 1
        switch press.key {
        case .leftArrow:
            model.nudgeSelection(dx: -step, dy: 0)
            return .handled
        case .rightArrow:
            model.nudgeSelection(dx: step, dy: 0)
            return .handled
        case .upArrow:
            model.nudgeSelection(dx: 0, dy: -step)
            return .handled
        case .downArrow:
            model.nudgeSelection(dx: 0, dy: step)
            return .handled
        case .delete, .deleteForward:
            model.deleteSelection()
            return .handled
        case .escape:
            model.escape()
            return .handled
        case .return:
            guard model.tool == .crop else { return .ignored }
            model.applyCrop()
            return .handled
        default:
            break
        }
        guard !shift, let tool = EditorModel.Tool.allCases.first(where: { $0.shortcut == key }) else {
            return .ignored
        }
        model.choose(tool)
        return .handled
    }
}

enum SelectionOverlay {
    @MainActor
    static func paint(_ model: EditorModel, scale: CGFloat, into context: inout GraphicsContext) {
        let marks = model.selectedAnnotations
        guard !marks.isEmpty else { return }
        let dash = StrokeStyle(lineWidth: 1 / scale, dash: [4 / scale, 3 / scale])
        for mark in marks {
            var outline = Path()
            let corners = AnnotationGeometry.outline(mark)
            outline.move(to: corners[0])
            for corner in corners.dropFirst() {
                outline.addLine(to: corner)
            }
            outline.closeSubpath()
            context.stroke(outline, with: .color(ShnappColor.primary), style: dash)
        }
        guard marks.count == 1, let mark = marks.first else { return }
        let radius = 4 / scale
        let rotate = AnnotationGeometry.rotationHandle(mark, scale: scale)
        let top = AnnotationGeometry.outline(mark)
        var stem = Path()
        stem.move(to: CGPoint(x: (top[0].x + top[1].x) / 2, y: (top[0].y + top[1].y) / 2))
        stem.addLine(to: rotate)
        context.stroke(stem, with: .color(ShnappColor.primary), lineWidth: 1 / scale)
        for (handle, position) in AnnotationGeometry.handles(mark, scale: scale) {
            let size = handle == .rotate ? radius * 1.2 : radius
            let circle = Path(ellipseIn: CGRect(x: position.x - size, y: position.y - size,
                                                width: size * 2, height: size * 2))
            context.fill(circle, with: .color(ShnappColor.primary))
            context.stroke(circle, with: .color(ShnappColor.surfaceElevated), lineWidth: 1.5 / scale)
        }
    }
}

enum CropOverlay {
    static func paint(_ crop: ImageRect?, view: ImageRect, scale: CGFloat, into context: inout GraphicsContext) {
        guard let crop else { return }
        var shade = Path(view.cgRect)
        shade.addRect(crop.cgRect)
        context.fill(shade, with: .color(ShnappColor.captureMask), style: FillStyle(eoFill: true))
        context.stroke(Path(crop.cgRect), with: .color(ShnappColor.captureSelection),
                       style: StrokeStyle(lineWidth: 1.5 / scale, dash: [6 / scale, 4 / scale]))
    }
}

/// The text box for a text mark, a callout being typed, or a callout reopened for editing. It is kept clear of the
/// floating chrome, so its style row and Done button stay clickable.
struct TextOverlay: View {
    let model: EditorModel
    let id: UUID
    let transform: CanvasTransform
    var stage: CGSize = .zero
    var pending: Annotation?
    @FocusState private var isFocused: Bool

    var body: some View {
        if let mark = pending ?? model.document.annotations.first(where: { $0.id == id }) {
            let scale = transform.scale
            let anchor = transform.stagePoint(CGPoint(x: CGFloat(mark.start.x), y: CGFloat(mark.start.y)))
            let origin = pending == nil ? anchor : CGPoint(x: anchor.x + 16, y: anchor.y + 16)
            let size = pending == nil
                ? TextMetrics.size(for: mark)
                : CGSize(width: 320, height: 120)
            let width = max(320, size.width * scale + 24)
            let height = max(44, size.height * scale + 12)
            let position = clampedPosition(origin, width: width, height: height)
            let field = RoundedRectangle(cornerRadius: ShnappRadius.md, style: .continuous)
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: Binding(
                    get: { model.textBinding(for: id) },
                    set: { model.setText($0, for: id) }),
                    selection: Binding(
                        get: { model.textSelection },
                        set: { model.textSelection = $0 }))
                    .font(Font(TextMetrics.font(for: mark)))
                    .foregroundStyle(AnnotationPainter.color(mark))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(width: width, height: height)
                    .editorGlass(in: field)
                    .editorFocusRing(isFocused, in: field)
                    .focused($isFocused)
                    .onAppear { isFocused = true }
                    .onKeyPress(keys: [.return]) { press in
                        guard press.modifiers.contains(.control) else { return .ignored }
                        model.finishTextEditing()
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        model.finishTextEditing()
                        return .handled
                    }
                    .onKeyPress(phases: .down) { press in
                        guard press.modifiers.contains(.command) else { return .ignored }
                        switch press.characters.lowercased() {
                        case "b": model.toggleTextStyle(.bold)
                        case "i": model.toggleTextStyle(.italic)
                        case "u": model.toggleTextStyle(.underline)
                        default: return .ignored
                        }
                        return .handled
                    }
                HStack(spacing: 8) {
                    if pending == nil {
                        ChromeIconButton(symbol: "bold", help: "Bold · ⌘B", size: ChromeMetrics.footerButtonSize) {
                            model.toggleTextStyle(.bold)
                        }
                        ChromeIconButton(symbol: "italic", help: "Italic · ⌘I", size: ChromeMetrics.footerButtonSize) {
                            model.toggleTextStyle(.italic)
                        }
                        ChromeIconButton(symbol: "underline", help: "Underline · ⌘U", size: ChromeMetrics.footerButtonSize) {
                            model.toggleTextStyle(.underline)
                        }
                    }
                    Text("Ctrl+Return or Esc")
                        .font(ShnappFont.bodySmall)
                        .foregroundStyle(ShnappColor.onSurfaceSecondary)
                    Spacer(minLength: 0)
                    Button("Done") { model.finishTextEditing() }
                        .buttonStyle(.borderedProminent)
                        .tint(ShnappColor.primary)
                        .controlSize(.small)
                        .font(ShnappFont.label)
                }
                .padding(.horizontal, 8)
                .frame(width: width, height: ChromeMetrics.minimumHitSize)
                .editorGlass(in: Capsule())
            }
            .offset(x: position.x, y: position.y)
        }
    }

    /// Keeps the box clear of the options panel, the tool bar and the footer, so Done and the style row stay clickable.
    private func clampedPosition(_ origin: CGPoint, width: CGFloat, height: CGFloat) -> CGPoint {
        let panelInset = model.inspectorVisible
            ? ChromeMetrics.panelWidth + 2 * ChromeMetrics.panelMargin
            : ChromeMetrics.panelMargin
        let toolbarBottom = ChromeMetrics.toolbarTop + ChromeMetrics.buttonSize + 12
        let minX = ChromeMetrics.panelMargin
        let maxX = max(minX, stage.width - panelInset - width)
        let minY = toolbarBottom + ChromeMetrics.panelMargin
        let maxY = max(minY, stage.height - ChromeMetrics.footerHeight - ChromeMetrics.panelMargin
            - height - 8 - ChromeMetrics.minimumHitSize)
        return CGPoint(x: min(max(origin.x, minX), maxX), y: min(max(origin.y, minY), maxY))
    }
}

/// Catches right-clicks over the canvas, so a menu can apply to the mark under the pointer.
struct RightClickCatcher: NSViewRepresentable {
    let accepts: (CGPoint) -> Bool
    let onRightClick: (CGPoint, NSEvent, NSView) -> Void

    func makeNSView(context: Context) -> RightClickView {
        RightClickView(accepts: accepts, onRightClick: onRightClick)
    }

    func updateNSView(_ nsView: RightClickView, context: Context) {
        nsView.accepts = accepts
        nsView.onRightClick = onRightClick
    }
}

final class RightClickView: NSView {
    var accepts: (CGPoint) -> Bool
    var onRightClick: (CGPoint, NSEvent, NSView) -> Void
    private var monitor: Any?

    init(accepts: @escaping (CGPoint) -> Bool, onRightClick: @escaping (CGPoint, NSEvent, NSView) -> Void) {
        self.accepts = accepts
        self.onRightClick = onRightClick
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("RightClickView is created in code only.")
    }

    override var isFlipped: Bool { true }

    /// The overlay only observes right-clicks; left-button drags must reach the canvas underneath.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
                self?.handle(event) ?? event
            }
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === window else { return event }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), accepts(point) else { return event }
        onRightClick(point, event, self)
        return nil
    }
}

/// Builds and shows the context menu for a right-click.
enum ContextMenuPresenter {
    @MainActor
    static func present(_ entries: [ContextMenuEntry], event: NSEvent, in view: NSView) {
        NSMenu.popUpContextMenu(menu(entries), with: event, for: view)
    }

    @MainActor
    private static func menu(_ entries: [ContextMenuEntry]) -> NSMenu {
        let root = NSMenu()
        root.autoenablesItems = false
        for entry in entries {
            switch entry {
            case .divider:
                root.addItem(.separator())
            case .item(let title, let enabled, let action):
                let item = NSMenuItem(title: title, action: #selector(ContextMenuTarget.run(_:)), keyEquivalent: "")
                item.target = ContextMenuTarget.shared
                item.representedObject = ContextMenuAction(action)
                item.isEnabled = enabled
                root.addItem(item)
            case .submenu(let title, let children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = menu(children)
                root.addItem(item)
            }
        }
        return root
    }
}

private final class ContextMenuAction: NSObject {
    let perform: () -> Void

    init(_ perform: @escaping () -> Void) {
        self.perform = perform
    }
}

private final class ContextMenuTarget: NSObject {
    @MainActor static let shared = ContextMenuTarget()

    @objc func run(_ sender: NSMenuItem) {
        (sender.representedObject as? ContextMenuAction)?.perform()
    }
}
