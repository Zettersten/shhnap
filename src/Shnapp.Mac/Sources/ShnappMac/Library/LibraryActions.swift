import AppKit

/// Finder, pasteboard and sharing actions for one shnapp. Bridge work stays in LibraryStore.
@MainActor
enum LibraryActions {
    static func share(_ summary: ShnappSummary, store: LibraryStore) async {
        do {
            let url = try await store.shareFile(for: summary)
            guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView else { return }
            let picker = NSSharingServicePicker(items: [url])
            let anchor = NSRect(origin: window.mouseLocationOutsideOfEventStream, size: .zero)
            picker.show(relativeTo: anchor, of: view, preferredEdge: .minY)
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }

    static func copyPath(_ summary: ShnappSummary, store: LibraryStore) async {
        do {
            let url = try await store.savePNG(for: summary.id)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path(percentEncoded: false), forType: .string)
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }

    static func showInFinder(_ summary: ShnappSummary, store: LibraryStore) async {
        do {
            let url = try await store.savePNG(for: summary.id)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }
}
