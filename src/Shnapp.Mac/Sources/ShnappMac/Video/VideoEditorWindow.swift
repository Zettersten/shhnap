import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Opens video projects in their own editor windows, one per project.
@MainActor
final class VideoEditorWindowController {
    static let shared = VideoEditorWindowController()

    private var windows: [UUID: NSWindow] = [:]
    private var closeObservers: [UUID: VideoEditorCloseObserver] = [:]
    private var models: [UUID: VideoEditorModel] = [:]

    /// Opens a saved project, or brings its window forward if it is already open. Call this from the library's Videos tab or a menu item.
    func open(id: UUID) async {
        if let window = windows[id] {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        do {
            let project = try await VideoLibrary.shared.project(id: id)
            present(VideoEditorModel(root: VideoLibrary.shared.root, project: project))
        } catch {
            VideoLibrary.shared.errorMessage = error.localizedDescription
        }
    }

    /// Opens a project that was just created, for example after a recording finishes.
    func present(_ model: VideoEditorModel) {
        let id = model.project.id
        if let window = windows[id] {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: VideoEditorView(model: model))
        window.title = model.project.title
        window.center()

        let observer = VideoEditorCloseObserver { [weak self] in
            model.pause()
            self?.windows[id] = nil
            self?.closeObservers[id] = nil
            self?.models[id] = nil
        }
        window.delegate = observer
        windows[id] = window
        closeObservers[id] = observer
        models[id] = model
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Waits for every open project's queued saves, for quit.
    func waitForSaves() async {
        for model in models.values {
            await model.waitForSaves()
        }
    }
}

private final class VideoEditorCloseObserver: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

/// File and pasteboard pickers used by the editor's import commands.
@MainActor
enum VideoPickers {
    static func chooseFile(_ types: [String], prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Writes an image on the pasteboard to a temporary PNG, so it can be imported like a file.
    static func pastedImageURL() -> URL? {
        let pasteboard = NSPasteboard.general
        guard let data = pasteboard.data(forType: .png)
            ?? pasteboard.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) })
        else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: "shnapp-paste-\(UUID().uuidString).png")
        do {
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }
}
