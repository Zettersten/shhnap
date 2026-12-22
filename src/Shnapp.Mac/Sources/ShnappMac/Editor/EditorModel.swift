import AppKit
import CoreGraphics
import Foundation
import Observation
import SwiftUI

enum ContextMenuEntry {
    case item(String, Bool, () -> Void)
    case divider
    case submenu(String, [ContextMenuEntry])
}

@MainActor
@Observable
final class EditorModel {
    enum Tool: String, CaseIterable, Identifiable {
        case select, rectangle, ellipse, line, arrow, text, step, redact, callout, magnify, shape, crop

        var id: String { rawValue }

        var title: String {
            switch self {
            case .select: "Select"
            case .rectangle: "Rectangle"
            case .ellipse: "Ellipse"
            case .line: "Line"
            case .arrow: "Arrow"
            case .text: "Text"
            case .step: "Step"
            case .redact: "Privacy"
            case .callout: "Callout"
            case .magnify: "Magnify"
            case .shape: "Shape"
            case .crop: "Crop"
            }
        }

        var symbol: String {
            switch self {
            case .select: "cursorarrow"
            case .rectangle: "rectangle"
            case .ellipse: "circle"
            case .line: "line.diagonal"
            case .arrow: "arrow.up.right"
            case .text: "textformat"
            case .step: "1.circle"
            case .redact: "eye.slash"
            case .callout: "text.bubble"
            case .magnify: "magnifyingglass.circle"
            case .shape: "star"
            case .crop: "crop"
            }
        }

        /// The single-key shortcut, which works while the canvas has focus.
        var shortcut: String {
            switch self {
            case .select: "v"
            case .rectangle: "r"
            case .ellipse: "o"
            case .line: "l"
            case .arrow: "a"
            case .text: "t"
            case .step: "s"
            case .redact: "p"
            case .callout: "n"
            case .magnify: "m"
            case .shape: "h"
            case .crop: "c"
            }
        }

        /// Tooltip text, with the single-key shortcut as its secondary part (DESIGN.md "Main annotation toolbar").
        var help: String {
            switch self {
            case .select: "Select or move · V"
            case .rectangle: "Rectangle · R"
            case .ellipse: "Ellipse · O"
            case .line: "Line · L"
            case .arrow: "Arrow · A"
            case .text: "Add text · T"
            case .step: "Numbered step · S"
            case .redact: "Cover, blur, or pixelate · P"
            case .callout: "Numbered callout · N"
            case .magnify: "Draw a zoom lens · M"
            case .shape: "Choose a shape · H"
            case .crop: "Drag to crop · C · Return applies · Esc cancels"
            }
        }

        var kind: AnnotationKind? {
            switch self {
            case .select, .crop: nil
            case .rectangle: .rectangle
            case .ellipse: .ellipse
            case .line: .line
            case .arrow: .arrow
            case .text: .text
            case .step: .step
            case .redact: .redaction
            case .callout: .callout
            case .magnify: .magnify
            case .shape: .shape
            }
        }
    }

    enum SaveState: Equatable {
        case saved
        case saving
        case failed(String)
    }

    enum CropField {
        case x, y, width, height
    }

    private enum Pointer {
        case tap(CGPoint)
        case creating
        case moving(CGPoint)
        case resizing(UUID, AnnotationGeometry.Handle)
        case rotating(UUID, CGPoint, Double)
        case marquee(CGPoint, [UUID])
        case cropping(CGPoint)
    }

    let base: CGImage
    let assets: RedactionAssets
    /// Zoom and pan for the canvas and the footer's zoom controls.
    let canvasView = CanvasViewState()
    private(set) var document: ShnappDocument
    var tool: Tool = .select
    /// Selected marks in the order they were picked; the last one drives the inspector.
    var selection: [UUID] = []
    var draft: Annotation?
    var marquee: ImageRect?
    var editingTextID: UUID?
    /// A callout being typed. It joins the document only once it has text.
    var pendingCallout: Annotation?
    var textSelection: TextSelection?
    var cropDraft: ImageRect?
    var cropLockedRatio: Double?
    var showGallery = false
    var inspectorVisible = true
    /// A brief confirmation such as "Copied" or "Saved", cleared by `showToast`'s timer.
    var toastMessage: String?
    /// Size of the saved shnapp.png, which the footer shows. Nil until the first save writes it.
    private(set) var exportPNGByteCount: Int?
    /// Style for new marks, and for the inspector when nothing is selected.
    var template = Annotation(kind: AnnotationKind.rectangle.rawValue,
                              start: ImagePoint(x: 0, y: 0), end: ImagePoint(x: 0, y: 0))
    var saveState: SaveState = .saved
    private(set) var isDragging = false
    private(set) var canUndo = false
    private(set) var canRedo = false

    private var undoStack: [ShnappDocument] = []
    private var redoStack: [ShnappDocument] = []
    private var gestureBase: ShnappDocument?
    private var pointer: Pointer?
    private var saveTask: Task<Void, Never>?
    private var lastWrite: Task<Void, Never>?
    private var revision = 0
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    private var lastStyleEdit = Date.distantPast

    init(document: ShnappDocument, base: CGImage) {
        self.document = document
        self.base = base
        self.assets = RedactionAssets.make(from: base)
        let id = document.id
        NotificationCenter.default.addObserver(forName: .shnappRenamed, object: nil, queue: .main) { [weak self] note in
            guard let renamed = note.userInfo?["id"] as? UUID, renamed == id,
                  let title = note.userInfo?["title"] as? String else { return }
            MainActor.assumeIsolated {
                self?.document.title = title
            }
        }
        exportPNGByteCount = Self.exportFileSize(for: id)
        if exportPNGByteCount == nil {
            persist()
        }
    }

    var environment: PaintEnvironment {
        PaintEnvironment(base: base, assets: assets)
    }

    /// The visible canvas in document pixels. Cropping and canvas growth both change it.
    var viewport: ImageRect {
        DocumentEdits.viewport(document)
    }

    var selectedAnnotations: [Annotation] {
        document.annotations.filter { selection.contains($0.id) }
    }

    var selectedEditableIDs: [UUID] {
        selectedAnnotations.filter { !$0.isFlattened && !$0.hiddenByCrop }.map(\.id)
    }

    var primaryAnnotation: Annotation? {
        guard let id = selection.last else { return nil }
        return document.annotations.first { $0.id == id }
    }

    /// The mark whose style the inspector shows and edits.
    var styleSource: Annotation {
        primaryAnnotation ?? template
    }

    func isSelected(_ id: UUID) -> Bool {
        selection.contains(id)
    }

    func choose(_ tool: Tool) {
        self.tool = tool
        if tool != .select {
            selection = []
        }
        if tool != .crop {
            cropDraft = nil
        }
    }

    /// Esc steps back one level: text, pending callout, crop, tool, then selection.
    func escape() {
        if editingTextID != nil || pendingCallout != nil {
            finishTextEditing()
        } else if tool == .crop, cropDraft != nil {
            cropDraft = nil
        } else if tool != .select {
            choose(.select)
        } else {
            selection = []
        }
    }

    // MARK: Pointer input

    func pointerDown(at point: CGPoint, tolerance: CGFloat, scale: CGFloat) {
        isDragging = true
        if editingTextID != nil || pendingCallout != nil {
            finishTextEditing()
        }
        let modifiers = NSEvent.modifierFlags
        let additive = modifiers.contains(.shift) || modifiers.contains(.command)
        switch tool {
        case .select:
            if selection.count == 1, let primary = primaryAnnotation,
               let handle = AnnotationGeometry.handle(at: point, in: primary, tolerance: tolerance, scale: scale) {
                gestureBase = document
                if handle == .rotate {
                    pointer = .rotating(primary.id, point, primary.rotationDegrees)
                } else {
                    pointer = .resizing(primary.id, handle)
                }
                return
            }
            if let hit = topmostEditable(at: point, tolerance: tolerance) {
                if additive {
                    toggleSelection(hit.id)
                    pointer = nil
                    return
                }
                if !isSelected(hit.id) {
                    selection = [hit.id]
                }
                gestureBase = document
                pointer = .moving(point)
                return
            }
            let base = additive ? selection : []
            if !additive {
                selection = []
            }
            marquee = ImageRect(x: Double(point.x), y: Double(point.y), width: 0, height: 0)
            pointer = .marquee(point, base)
        case .text, .step, .callout:
            pointer = .tap(clamped(point))
        case .crop:
            cropDraft = nil
            pointer = .cropping(clamped(point))
        default:
            guard let kind = tool.kind else { return }
            selection = []
            let start = clamped(point)
            draft = makeMark(kind: kind, start: start, end: start)
            pointer = .creating
        }
    }

    func pointerDrag(to point: CGPoint) {
        guard let pointer else { return }
        let modifiers = NSEvent.modifierFlags
        switch pointer {
        case .tap:
            break
        case .creating:
            guard var mark = draft else { return }
            var end = clamped(point)
            if modifiers.contains(.shift), mark.isLineKind {
                let dx = abs(end.x - mark.start.x), dy = abs(end.y - mark.start.y)
                end = dx >= dy ? CGPoint(x: end.x, y: mark.start.y) : CGPoint(x: mark.start.x, y: end.y)
            }
            mark.end = ImagePoint(point: end)
            draft = mark
        case .moving(let origin):
            guard let base = gestureBase else { return }
            var dx = (point.x - origin.x).rounded()
            var dy = (point.y - origin.y).rounded()
            if modifiers.contains(.shift) {
                if abs(dx) >= abs(dy) { dy = 0 } else { dx = 0 }
            }
            document = DocumentEdits.move(base, ids: Set(selectedEditableIDs), dx: Double(dx), dy: Double(dy))
        case .resizing(let id, let handle):
            guard let base = gestureBase, let mark = base.annotations.first(where: { $0.id == id }) else { return }
            var resized = AnnotationGeometry.resize(mark, handle: handle, to: point)
            resized.start = ImagePoint(x: resized.start.x.rounded(), y: resized.start.y.rounded())
            resized.end = ImagePoint(x: resized.end.x.rounded(), y: resized.end.y.rounded())
            document = DocumentEdits.update(base, resized)
        case .rotating(let id, let start, let startDegrees):
            guard let base = gestureBase, let mark = base.annotations.first(where: { $0.id == id }) else { return }
            var rotated = mark
            rotated.rotationDegrees = AnnotationGeometry.rotation(
                for: mark, pointer: point, start: start, startDegrees: startDegrees,
                snap: modifiers.contains(.shift))
            document = DocumentEdits.update(base, rotated)
        case .marquee(let origin, let base):
            let area = ImageRect(start: ImagePoint(point: origin), end: ImagePoint(point: point))
            marquee = area
            let hits = document.annotations.filter { mark in
                !mark.isFlattened && !mark.hiddenByCrop
                    && mark.transformedBounds(mark.localBox).intersection(area) != nil
            }.map(\.id)
            selection = base + hits.filter { !base.contains($0) }
        case .cropping(let origin):
            let current = clamped(point)
            cropDraft = ImageRect(start: ImagePoint(point: origin), end: ImagePoint(point: current))
        }
    }

    func pointerUp(at point: CGPoint) {
        isDragging = false
        let finished = pointer
        pointer = nil
        switch finished {
        case .tap(let origin)?:
            switch tool {
            case .text: createText(at: origin)
            case .step: createStep(at: origin)
            case .callout: beginCallout(at: origin)
            default: break
            }
        case .creating?:
            if var mark = draft, isLargeEnough(mark) {
                if mark.kind == AnnotationKind.magnify.rawValue {
                    mark = enlargedToMinimum(mark)
                }
                addMark(mark)
            }
            draft = nil
        case .moving?, .resizing?, .rotating?:
            endGesture()
        case .marquee?:
            marquee = nil
        case .cropping?:
            if let rect = cropDraft, rect.width < 2 || rect.height < 2 {
                cropDraft = nil
            }
        case nil:
            break
        }
    }

    /// Double-clicking text or a callout reopens its text for editing.
    func beginEditingText(at point: CGPoint, tolerance: CGFloat) {
        guard let hit = topmostEditable(at: point, tolerance: tolerance),
              hit.kind == AnnotationKind.text.rawValue || hit.kind == AnnotationKind.callout.rawValue else { return }
        selection = [hit.id]
        tool = .select
        textSelection = nil
        snapshot()
        editingTextID = hit.id
    }

    /// Reopens the selected text or callout for editing, from the inspector.
    func editSelectedText() {
        guard let mark = primaryAnnotation, !mark.isFlattened,
              mark.kind == AnnotationKind.text.rawValue || mark.kind == AnnotationKind.callout.rawValue else { return }
        tool = .select
        textSelection = nil
        editingTextID = mark.id
    }

    func endTextEditing() {
        finishTextEditing()
    }

    func finishTextEditing() {
        if let id = editingTextID {
            editingTextID = nil
            textSelection = nil
            if let mark = document.annotations.first(where: { $0.id == id }),
               mark.kind == AnnotationKind.text.rawValue,
               mark.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                removeAnnotations([id])
            }
        }
        if let callout = pendingCallout {
            pendingCallout = nil
            textSelection = nil
            if !callout.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                addMark(callout)
            }
        }
    }

    func textBinding(for id: UUID) -> String {
        if let pending = pendingCallout, pending.id == id {
            return pending.text
        }
        return document.annotations.first { $0.id == id }?.text ?? ""
    }

    func setText(_ text: String, for id: UUID) {
        let limited = String(text.prefix(2_000))
        if pendingCallout?.id == id {
            pendingCallout?.text = limited
            return
        }
        guard var mark = document.annotations.first(where: { $0.id == id }), mark.text != limited else { return }
        mark.text = limited
        let next = DocumentEdits.update(document, mark)
        guard next != document else { return }
        document = next
        persist()
    }

    /// Creates a text mark at the pointer and starts typing in it.
    func createText(at origin: CGPoint) {
        let mark = makeMark(kind: .text, start: clamped(origin), end: clamped(origin))
        addMark(mark)
        editingTextID = mark.id
    }

    /// Pastes plain text as a text mark, centered in the visible area.
    func paste() {
        let pasteboard = NSPasteboard.general
        let types = pasteboard.types ?? []
        if types.contains(.png) || types.contains(.tiff), let image = NSImage(pasteboard: pasteboard),
           let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
           let png = ImageFiles.pngData(cgImage) {
            addImage(png: png, width: cgImage.width, height: cgImage.height)
        } else if let text = pasteboard.string(forType: .string), !text.isEmpty {
            var mark = makeMark(kind: .text, start: .zero, end: .zero)
            mark.text = String(text.prefix(2_000))
            let size = TextMetrics.size(for: mark)
            let view = viewport
            mark.start = ImagePoint(x: view.x + (view.width - Double(size.width)) / 2,
                                    y: view.y + (view.height - Double(size.height)) / 2)
            addMark(mark)
        }
    }

    /// Adds a photo as a movable image layer. The camera button calls this with the captured frame.
    @discardableResult
    func addPhotoLayer(_ image: CGImage) -> Bool {
        guard let png = ImageFiles.pngData(image) else { return false }
        addImage(png: png, width: image.width, height: image.height)
        return true
    }

    private func addImage(png: Data, width: Int, height: Int) {
        guard png.count <= 32 * 1024 * 1024, width > 0, height > 0, width <= 12_000, height <= 12_000,
              width * height <= 40_000_000 else { return }
        let view = viewport
        let fit = min(1, view.width * 0.9 / Double(width), view.height * 0.9 / Double(height))
        let size = CGSize(width: (Double(width) * fit).rounded(), height: (Double(height) * fit).rounded())
        let origin = CGPoint(x: view.x + (view.width - size.width) / 2, y: view.y + (view.height - size.height) / 2)
        var mark = makeMark(kind: .image, start: origin,
                            end: CGPoint(x: origin.x + size.width, y: origin.y + size.height))
        mark.imagePngBase64 = png.base64EncodedString()
        addMark(mark)
    }

    // MARK: Commands

    func selectAll() {
        selection = DocumentEdits.editableIDs(document)
    }

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        removeAnnotations(selectedEditableIDs)
    }

    func duplicateSelection() {
        let ids = Set(selectedEditableIDs)
        guard !ids.isEmpty, let result = DocumentEdits.clone(document, ids: ids) else { return }
        snapshot()
        document = result.document
        selection = result.ids
        persist()
    }

    func nudgeSelection(dx: CGFloat, dy: CGFloat) {
        let ids = Set(selectedEditableIDs)
        guard !ids.isEmpty else { return }
        recordStyleUndo()
        let next = DocumentEdits.move(document, ids: ids, dx: Double(dx), dy: Double(dy))
        guard next != document else { return }
        document = next
        persist()
    }

    func bringToFront() {
        reorder { DocumentEdits.bringToFront($0, ids: Set(selectedEditableIDs)) }
    }

    func sendToBack() {
        reorder { DocumentEdits.sendToBack($0, ids: Set(selectedEditableIDs)) }
    }

    func flipSelection(horizontal: Bool) {
        transformSelection { mark in
            if horizontal {
                mark.flipHorizontal.toggle()
            } else {
                mark.flipVertical.toggle()
            }
        }
    }

    func rotateSelection(by degrees: Double) {
        transformSelection { mark in
            mark.rotationDegrees = ContentTransform.normalize(mark.rotationDegrees + degrees)
        }
    }

    /// Freezes the selected marks into pixels. Their rendered result stays exactly as it looks now.
    func flattenSelection() {
        let ids = selectedEditableIDs
        guard !ids.isEmpty else { return }
        let canvas = DocumentEdits.canvas(document)
        var rasters: [UUID: (png: String, bounds: ImageRect)] = [:]
        let ordered = DocumentEdits.orderedAnnotations(document)
        for (index, mark) in ordered.enumerated() where ids.contains(mark.id) {
            let area = mark.contentBounds.wholePixels
            guard let bounds = area.intersection(canvas)?.wholePixels else { continue }
            let backdrop = Array(ordered[..<index])
            guard let image = EditorExport.rasterize(mark, backdrop: backdrop, environment: environment, bounds: bounds),
                  let png = ImageFiles.pngData(image) else { continue }
            rasters[mark.id] = (png.base64EncodedString(), bounds)
        }
        guard !rasters.isEmpty else { return }
        snapshot()
        document = DocumentEdits.flatten(document, rasters: rasters)
        selection = selection.filter { id in document.annotations.contains { $0.id == id && !$0.isFlattened } }
        persist()
    }

    func toggleSelection(_ id: UUID) {
        if let index = selection.firstIndex(of: id) {
            selection.remove(at: index)
        } else {
            selection.append(id)
        }
    }

    /// Applies inspector changes to the selection, or to the defaults for new marks.
    func editStyle(_ change: (inout Annotation) -> Void) {
        let ids = selectedEditableIDs
        guard !ids.isEmpty else {
            change(&template)
            return
        }
        recordStyleUndo()
        var replacements: [UUID: Annotation] = [:]
        for mark in document.annotations where ids.contains(mark.id) {
            var edited = mark
            change(&edited)
            replacements[mark.id] = edited
        }
        let next = DocumentEdits.replace(document, replacements, trimmed: false)
        guard next != document else { return }
        document = next
        persist()
    }

    /// Bold, italic, or underline over the selected range while text is being edited.
    func toggleTextStyle(_ style: DocumentEdits.TextStyle) {
        guard let id = editingTextID, let range = selectedTextRange(),
              let mark = document.annotations.first(where: { $0.id == id }) else { return }
        snapshot()
        let styled = DocumentEdits.applyStyle(mark, range: range, style: style)
        document = DocumentEdits.update(document, styled)
        persist()
    }

    func selectedTextRange() -> Range<Int>? {
        guard let id = editingTextID, let mark = document.annotations.first(where: { $0.id == id }),
              case .selection(let range)? = textSelection?.indices else { return nil }
        let lower = range.lowerBound.utf16Offset(in: mark.text)
        let upper = range.upperBound.utf16Offset(in: mark.text)
        return lower < upper ? lower..<upper : nil
    }

    func rename(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= ShnappTitleLimit.maximum, trimmed != document.title else { return }
        document.title = trimmed
        persist()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(document)
        document = previous
        reconcileSelection()
        persist()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        document = next
        reconcileSelection()
        persist()
    }

    func flattenedImage() -> CGImage? {
        EditorExport.flatten(document: document, base: base, assets: assets)
    }

    /// Copies the flattened shnapp to the clipboard, then confirms with a toast.
    func copyImage() {
        guard let image = flattenedImage() else { return }
        EditorExport.copyToPasteboard(image)
        showToast("Copied")
    }

    /// Saves the flattened shnapp as a PNG at a location the user picks.
    func exportImage() {
        guard let image = flattenedImage() else { return }
        EditorExport.savePNG(image, suggestedName: document.title) { [weak self] in
            self?.showToast("Saved")
        }
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1_600))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    /// Writes any pending change right away, for example when the window closes.
    func flushPendingSave() async {
        if saveState == .saving {
            saveTask?.cancel()
            await queueWrite().value
        } else {
            await lastWrite?.value
        }
    }

    // MARK: Crop

    /// The rectangle shown in the crop fields: the draft, or the current view when nothing is drawn.
    var cropRect: ImageRect {
        cropDraft ?? viewport
    }

    func setCropField(_ field: CropField, to value: Double) {
        guard value.isFinite else { return }
        var rect = cropRect
        let view = viewport
        switch field {
        case .x: rect.x = value.rounded()
        case .y: rect.y = value.rounded()
        case .width:
            rect.width = max(1, value.rounded())
            if let ratio = cropLockedRatio { rect.height = max(1, (rect.width / ratio).rounded()) }
        case .height:
            rect.height = max(1, value.rounded())
            if let ratio = cropLockedRatio { rect.width = max(1, (rect.height * ratio).rounded()) }
        }
        cropDraft = clampedCrop(rect, to: view)
    }

    func toggleCropLock() {
        if cropLockedRatio == nil {
            let rect = cropRect
            cropLockedRatio = rect.width / max(1, rect.height)
        } else {
            cropLockedRatio = nil
        }
    }

    /// Fits the largest rectangle of a ratio, centered on the current crop.
    func setCropRatio(width: Double, height: Double) {
        let rect = cropRect
        let ratio = width / height
        var fitWidth = min(rect.width, rect.height * ratio)
        var fitHeight = fitWidth / ratio
        fitWidth = fitWidth.rounded()
        fitHeight = fitHeight.rounded()
        let centered = ImageRect(x: (rect.x + rect.width / 2 - fitWidth / 2).rounded(),
                                 y: (rect.y + rect.height / 2 - fitHeight / 2).rounded(),
                                 width: max(1, fitWidth), height: max(1, fitHeight))
        cropLockedRatio = ratio
        cropDraft = clampedCrop(centered, to: viewport)
    }

    func applyCrop() {
        guard let rect = cropDraft, let next = DocumentEdits.applyCrop(document, rect: rect) else { return }
        cropDraft = nil
        cropLockedRatio = nil
        guard next != document else { return }
        snapshot()
        document = next
        reconcileSelection()
        persist()
    }

    func cancelCrop() {
        cropDraft = nil
        cropLockedRatio = nil
    }

    func resetCrop() {
        let next = DocumentEdits.resetCrop(document)
        guard next != document else { return }
        snapshot()
        document = next
        reconcileSelection()
        persist()
    }

    // MARK: Context menu

    /// Entries for a right-click at a canvas point. The clicked mark joins the selection first.
    func contextMenuEntries(at point: CGPoint, tolerance: CGFloat) -> [ContextMenuEntry] {
        if let hit = topmostEditable(at: point, tolerance: tolerance) {
            if !isSelected(hit.id) {
                selection = [hit.id]
            }
            let editable = !selectedEditableIDs.isEmpty
            let transform: [ContextMenuEntry] = [
                .item("Flip Horizontal", editable, { [weak self] in self?.flipSelection(horizontal: true) }),
                .item("Flip Vertical", editable, { [weak self] in self?.flipSelection(horizontal: false) }),
                .divider,
                .item("Rotate 45° Clockwise", editable, { [weak self] in self?.rotateSelection(by: 45) }),
                .item("Rotate 45° Counterclockwise", editable, { [weak self] in self?.rotateSelection(by: -45) }),
                .item("Rotate 90° Clockwise", editable, { [weak self] in self?.rotateSelection(by: 90) }),
                .item("Rotate 90° Counterclockwise", editable, { [weak self] in self?.rotateSelection(by: -90) }),
                .item("Rotate 135° Clockwise", editable, { [weak self] in self?.rotateSelection(by: 135) }),
                .item("Rotate 135° Counterclockwise", editable, { [weak self] in self?.rotateSelection(by: -135) }),
                .item("Rotate 180°", editable, { [weak self] in self?.rotateSelection(by: 180) }),
            ]
            return [
                .item("Clone", editable, { [weak self] in self?.duplicateSelection() }),
                .item("Bring to Front", editable, { [weak self] in self?.bringToFront() }),
                .item("Send to Back", editable, { [weak self] in self?.sendToBack() }),
                .item("Flatten", editable, { [weak self] in self?.flattenSelection() }),
                .item("Delete", editable, { [weak self] in self?.deleteSelection() }),
                .divider,
                .submenu("Transform", transform),
            ]
        }
        return [
            .item("Paste", true, { [weak self] in self?.paste() }),
            .item("Select All", true, { [weak self] in self?.selectAll() }),
        ]
    }

    // MARK: Hit testing

    func topmostEditable(at point: CGPoint, tolerance: CGFloat) -> Annotation? {
        DocumentEdits.orderedAnnotations(document).last { mark in
            !mark.isFlattened && !mark.hiddenByCrop && AnnotationGeometry.hit(mark, at: point, tolerance: tolerance)
        }
    }

    // MARK: Internals

    private func clamped(_ point: CGPoint) -> CGPoint {
        point
    }

    private func clampedCrop(_ rect: ImageRect, to view: ImageRect) -> ImageRect {
        let left = min(max(rect.x, view.x), view.right - 1)
        let top = min(max(rect.y, view.y), view.bottom - 1)
        let width = min(max(1, rect.width), view.right - left)
        let height = min(max(1, rect.height), view.bottom - top)
        return ImageRect(x: left.rounded(), y: top.rounded(), width: width.rounded(), height: height.rounded())
    }

    private func transformSelection(_ change: (inout Annotation) -> Void) {
        let ids = selectedEditableIDs
        guard !ids.isEmpty else { return }
        var replacements: [UUID: Annotation] = [:]
        for mark in document.annotations where ids.contains(mark.id) {
            var edited = mark
            change(&edited)
            replacements[mark.id] = edited
        }
        let next = DocumentEdits.replace(document, replacements, trimmed: true)
        guard next != document else { return }
        snapshot()
        document = next
        persist()
    }

    private func reorder(_ change: (ShnappDocument) -> ShnappDocument) {
        let next = change(document)
        guard next != document else { return }
        snapshot()
        document = next
        persist()
    }

    private func addMark(_ mark: Annotation) {
        guard let next = DocumentEdits.add(document, mark) else { return }
        snapshot()
        document = next
        selection = [mark.id]
        persist()
    }

    private func beginCallout(at origin: CGPoint) {
        pendingCallout = makeMark(kind: .callout, start: origin, end: origin)
        selection = []
        textSelection = nil
    }

    private func createStep(at center: CGPoint) {
        let radius = CGFloat(template.stepDiameter) / 2
        let mark = makeMark(kind: .step, start: center, end: CGPoint(x: center.x + radius, y: center.y + radius))
        addMark(mark)
    }

    private func removeAnnotations(_ ids: [UUID]) {
        let next = DocumentEdits.remove(document, ids: Set(ids))
        guard next != document else { return }
        snapshot()
        document = next
        selection = selection.filter { !ids.contains($0) }
        reconcileSelection()
        persist()
    }

    private func makeMark(kind: AnnotationKind, start: CGPoint, end: CGPoint) -> Annotation {
        var mark = template
        mark.id = UUID()
        mark.kind = kind.rawValue
        mark.start = ImagePoint(point: start)
        mark.end = ImagePoint(point: end)
        mark.text = ""
        mark.stepNumber = 0
        mark.stepReset = false
        mark.stepExpandsCanvas = false
        mark.startCap = "None"
        mark.endCap = "None"
        mark.rotationDegrees = 0
        mark.flipHorizontal = false
        mark.flipVertical = false
        mark.linePoints = []
        mark.allowCurves = false
        mark.curveMidpoint = nil
        mark.imagePngBase64 = nil
        mark.imageSourceCrop = nil
        mark.visibilityClip = nil
        mark.visibilityPolygon = []
        mark.hiddenByCrop = false
        mark.isFlattened = false
        mark.rasterizedBounds = nil
        mark.flattenOrder = 0
        mark.calloutNumber = 0
        mark.calloutSide = "Left"
        mark.hideOutline = false
        if kind != .text {
            mark.textStyleRuns = []
            mark.textBoxWidth = 0
            mark.textBoxHeight = 0
            mark.textPadding = 0
            mark.textBorderArgb = 0
            mark.textBorderWidth = 0
        }
        if kind == .magnify {
            mark.magnifyZoom = template.magnifyZoom >= 1.25 ? template.magnifyZoom : 2
            mark.magnifyShape = template.magnifyShape
        } else {
            mark.magnifyZoom = 0
        }
        return mark
    }

    private func isLargeEnough(_ mark: Annotation) -> Bool {
        if mark.isLineKind {
            return hypot(mark.end.x - mark.start.x, mark.end.y - mark.start.y) >= 4
        }
        let rect = mark.rect
        return rect.width >= 3 && rect.height >= 3
    }

    private func enlargedToMinimum(_ mark: Annotation) -> Annotation {
        var sized = mark
        let rect = mark.rect
        let minimum = 48.0
        let dx = mark.end.x - mark.start.x
        let dy = mark.end.y - mark.start.y
        let width = max(minimum, rect.width)
        let height = max(minimum, rect.height)
        sized.end = ImagePoint(x: mark.start.x + (dx < 0 ? -width : width),
                               y: mark.start.y + (dy < 0 ? -height : height))
        return sized
    }

    private func endGesture() {
        guard let base = gestureBase else { return }
        gestureBase = nil
        guard document != base else { return }
        pushUndo(base)
        persist()
    }

    private func snapshot() {
        pushUndo(document)
    }

    private func pushUndo(_ state: ShnappDocument) {
        undoStack.append(state)
        if undoStack.count > 200 {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
        refreshHistory()
    }

    /// Slider drags and arrow-key nudges arrive as many small edits; group those into one undo step.
    private func recordStyleUndo() {
        if Date.now.timeIntervalSince(lastStyleEdit) > 0.8 {
            snapshot()
        }
        lastStyleEdit = .now
    }

    private func reconcileSelection() {
        selection = selection.filter { id in document.annotations.contains { $0.id == id && !$0.hiddenByCrop } }
        if let editingTextID, !document.annotations.contains(where: { $0.id == editingTextID }) {
            self.editingTextID = nil
        }
        refreshHistory()
    }

    private func refreshHistory() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    private func persist() {
        revision += 1
        saveState = .saving
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch {
                return
            }
            await self?.queueWrite().value
        }
    }

    /// Writes run one after another, each reading the document as it is when its turn comes.
    private func queueWrite() -> Task<Void, Never> {
        let previous = lastWrite
        let write = Task { [weak self] in
            await previous?.value
            await self?.save()
        }
        lastWrite = write
        return write
    }

    private func save() async {
        let captured = revision
        let snapshot = document
        let flattened = EditorExport.flatten(document: snapshot, base: base, assets: assets)
        let preview = flattened.flatMap { ImageFiles.thumbnail($0, maxSide: 960) }
        do {
            try await LibraryStore.shared.persist(snapshot, preview: preview)
        } catch {
            saveState = .failed("Shnapp needs another try")
            return
        }
        if let flattened {
            await writeExportPNG(flattened)
        }
        if captured == revision {
            saveState = .saved
        }
    }

    /// Keeps shnapp.png current, as the Windows app does, so the footer can show its size.
    private func writeExportPNG(_ image: CGImage) async {
        let id = document.id
        let root = LibraryStore.shared.root
        let size = await Task.detached { () -> Int? in
            guard let data = ImageFiles.pngData(image),
                  let directory = try? CoreBridge.documentDirectory(root: root, id: id) else { return nil }
            do {
                try data.write(to: directory.appending(path: "shnapp.png"), options: .atomic)
                return data.count
            } catch {
                return nil
            }
        }.value
        if let size {
            exportPNGByteCount = size
        }
    }

    private static func exportFileSize(for id: UUID) -> Int? {
        guard let directory = try? CoreBridge.documentDirectory(root: LibraryStore.shared.root, id: id) else {
            return nil
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: directory.appending(path: "shnapp.png").path)
        return (attributes?[.size] as? NSNumber)?.intValue
    }
}

enum ShnappTitleLimit {
    static let maximum = 120
}
