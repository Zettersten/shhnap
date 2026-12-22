import AppKit
import CoreGraphics
import CoreImage
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// The visible area of a shnapp, drawn at its pixel size. Export and copy both use it.
struct FlattenedImageView: View {
    let document: ShnappDocument
    let environment: PaintEnvironment

    var body: some View {
        let view = DocumentEdits.viewport(document)
        Canvas { context, _ in
            context.translateBy(x: CGFloat(-view.x), y: CGFloat(-view.y))
            AnnotationPainter.paintDocument(document, environment: environment, into: &context)
        }
        .frame(width: CGFloat(view.width), height: CGFloat(view.height))
    }
}

/// One mark, drawn at the origin of its own raster.
struct ElementRasterView: View {
    let mark: Annotation
    let backdrop: [Annotation]
    let environment: PaintEnvironment
    let bounds: ImageRect

    var body: some View {
        Canvas { context, _ in
            context.translateBy(x: CGFloat(-bounds.x), y: CGFloat(-bounds.y))
            AnnotationPainter.paint(mark, backdrop: backdrop, environment: environment, into: &context)
        }
        .frame(width: CGFloat(bounds.width), height: CGFloat(bounds.height))
    }
}

@MainActor
enum EditorExport {
    static func flatten(document: ShnappDocument, base: CGImage, assets: RedactionAssets) -> CGImage? {
        let renderer = ImageRenderer(content: FlattenedImageView(
            document: document, environment: PaintEnvironment(base: base, assets: assets)))
        renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        guard document.hasWindowShadow else { return image }
        return withWindowShadow(image) ?? image
    }

    /// Renders one mark over its backdrop at whole-pixel bounds, for freezing into the background.
    static func rasterize(_ mark: Annotation, backdrop: [Annotation], environment: PaintEnvironment,
                          bounds: ImageRect) -> CGImage? {
        let renderer = ImageRenderer(content: ElementRasterView(
            mark: mark, backdrop: backdrop, environment: environment, bounds: bounds))
        renderer.scale = 1
        return renderer.cgImage
    }

    /// Matches the Windows export: an 86-alpha black shadow, blurred and offset 8 px downward, in a 64×72 margin.
    static func withWindowShadow(_ image: CGImage) -> CGImage? {
        let content = CIImage(cgImage: image)
        let mask = content.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 86.0 / 255.0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        ])
        let blurred = mask.applyingGaussianBlur(sigma: 12)
        let contentPlaced = content.transformed(by: CGAffineTransform(translationX: 32, y: 40))
        let shadowPlaced = blurred.transformed(by: CGAffineTransform(translationX: 32, y: 32))
        let composed = contentPlaced.composited(over: shadowPlaced)
        let rect = CGRect(x: 0, y: 0, width: image.width + 64, height: image.height + 72)
        return CIContext().createCGImage(composed, from: rect)
    }

    static func copyToPasteboard(_ image: CGImage) {
        guard let data = ImageFiles.pngData(image) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .png)
    }

    static func savePNG(_ image: CGImage, suggestedName: String, onSaved: @escaping () -> Void = {}) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(suggestedName).png"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try ImageFiles.writePNG(image, to: url)
                onSaved()
            } catch {
                return
            }
        }
    }
}

@MainActor
final class EditorWindowController {
    static let shared = EditorWindowController()

    private var windows: [UUID: NSWindow] = [:]
    private var closeObservers: [UUID: CloseObserver] = [:]
    private var models: [UUID: EditorModel] = [:]

    func open(id: UUID) async {
        if let window = windows[id] {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        guard let (document, base) = await loadDocument(id: id) else { return }
        present(EditorModel(document: document, base: base))
    }

    /// Developer check: renders a saved document to a PNG exactly as Save would flatten it.
    func exportFlattened(id: UUID, to url: URL) async {
        guard let (document, base) = await loadDocument(id: id) else { return }
        let assets = RedactionAssets.make(from: base)
        guard let image = EditorExport.flatten(document: document, base: base, assets: assets),
              (try? ImageFiles.writePNG(image, to: url)) != nil else { return }
    }

    /// Adds a photo as a movable layer to a shnapp whose editor is open. Returns false when it isn't open.
    @discardableResult
    func addPhotoLayer(_ image: CGImage, toDocument id: UUID) -> Bool {
        guard let model = models[id] else { return false }
        model.tool = .select
        return model.addPhotoLayer(image)
    }

    func isOpen(_ id: UUID) -> Bool {
        models[id] != nil
    }

    /// Writes an open editor's pending edits so the saved file matches what is on screen.
    func flushPendingSave(_ id: UUID) async {
        await models[id]?.flushPendingSave()
    }

    /// Writes every open editor's pending edits before the app quits.
    func flushAllPendingSaves() async {
        for model in models.values {
            await model.flushPendingSave()
        }
    }

    func close(_ id: UUID) {
        windows[id]?.close()
    }

    private func loadDocument(id: UUID) async -> (ShnappDocument, CGImage)? {
        let root = LibraryStore.shared.root
        do {
            return try await Task.detached { () -> (ShnappDocument, CGImage)? in
                guard let document = try CoreBridge.openDocument(root: root, id: id) else { return nil }
                let directory = try CoreBridge.documentDirectory(root: root, id: id)
                guard let base = ImageFiles.readImage(at: directory.appending(path: "original.png")) else { return nil }
                return (document, base)
            }.value
        } catch {
            LibraryStore.shared.errorMessage = error.localizedDescription
            return nil
        }
    }

    /// Opens a freshly created document, already saved to the library.
    func present(_ model: EditorModel) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: EditorView(model: model))
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.center()
        syncTitle(of: model, in: window)

        let id = model.document.id
        let observer = CloseObserver { [weak self] in
            Task { @MainActor in
                await model.flushPendingSave()
                self?.windows[id] = nil
                self?.closeObservers[id] = nil
                self?.models[id] = nil
            }
        }
        window.delegate = observer
        windows[id] = window
        closeObservers[id] = observer
        models[id] = model
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Keeps the window title, shown to Window menus and assistive tech, in step with renames.
    private func syncTitle(of model: EditorModel, in window: NSWindow) {
        window.title = model.document.title
        withObservationTracking {
            _ = model.document.title
        } onChange: { [weak model, weak window] in
            Task { @MainActor in
                guard let model, let window else { return }
                EditorWindowController.shared.syncTitle(of: model, in: window)
            }
        }
    }
}

private final class CloseObserver: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}
