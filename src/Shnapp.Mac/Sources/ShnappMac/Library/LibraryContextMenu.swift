import SwiftUI

struct LibraryContextMenu: View {
    let summary: ShnappSummary
    let store: LibraryStore
    let browser: LibraryBrowserModel

    /// Right-clicking a selected item acts on the whole selection; any other item acts alone.
    private var deletionIDs: [UUID] {
        browser.selection.contains(summary.id) && browser.selection.count > 1
            ? Array(browser.selection)
            : [summary.id]
    }

    var body: some View {
        Button("Open") { browser.open(summary.id) }
        Button("Rename…") { browser.renaming = LibraryRenameModel(summary: summary) }
        Button("Clone") { Task { await store.clone(summary.id) } }
        Button("Share…") { Task { await LibraryActions.share(summary, store: store) } }
        Divider()
        Button("Copy Saved PNG Path") { Task { await LibraryActions.copyPath(summary, store: store) } }
        Button("Show in Finder") { Task { await LibraryActions.showInFinder(summary, store: store) } }
        Divider()
        Button(deletionIDs.count > 1 ? "Delete \(deletionIDs.count) Selected" : "Delete", role: .destructive) {
            browser.requestDelete(deletionIDs)
        }
    }
}
