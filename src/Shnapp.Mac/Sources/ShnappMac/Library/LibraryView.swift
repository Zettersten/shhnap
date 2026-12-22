import AppKit
import SwiftUI

struct LibraryView: View {
    @Bindable var store: LibraryStore
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var browser: LibraryBrowserModel { store.browser }

    private var trimmedQuery: String {
        store.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visible: [ShnappSummary] {
        let query = trimmedQuery
        let matching = query.isEmpty
            ? store.summaries
            : store.summaries.filter { $0.title.localizedCaseInsensitiveContains(query) }
        return browser.sort.sorted(matching, fileSizes: store.fileSizes)
    }

    private var visibleIDs: [UUID] {
        visible.map(\.id)
    }

    private var countText: String {
        if browser.kind == .videos {
            return LibraryFormat.count(VideoLibrary.shared.summaries.count, singular: "recording", plural: "recordings")
        }
        let total = store.summaries.count
        let all = LibraryFormat.count(total, singular: "shnapp", plural: "shnapps")
        return trimmedQuery.isEmpty ? all : "\(visible.count) of \(all)"
    }

    private var statusText: String {
        if browser.kind == .videos {
            return countText
        }
        return store.hasLoaded && !store.summaries.isEmpty ? countText : "Ready to shnapp · close returns to the tray"
    }

    private var deleteTitle: String {
        let count = browser.pendingDeletion.count
        return count == 1 ? "Delete this shnapp?" : "Delete \(count) shnapps?"
    }

    var body: some View {
        VStack(spacing: 0) {
            if browser.kind == .screenshots {
                LibraryCommandBar(browser: browser, query: $store.query, searchFocused: $searchFocused)
            }
            content
                .padding(.top, browser.kind == .videos ? LibraryLayout.contentPadding : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        }
        .background(ShnappColor.canvasBase)
        .tint(ShnappColor.primary)
        .animation(ShnappMotion.fast, value: store.errorMessage)
        .background { shortcuts }
        .background {
            LibraryMouseNavigation(
                onBack: { browser.goBack() },
                onForward: { browser.goForward() })
        }
        .onDeleteCommand {
            if !searchFocused {
                browser.requestDelete(Array(browser.selection))
            }
        }
        .onExitCommand { browser.clearSelection() }
        .onChange(of: visibleIDs) { _, ids in
            browser.retainSelection(in: ids)
        }
        .toolbar { libraryToolbar }
        .navigationTitle("Shnapp")
        .confirmationDialog(
            deleteTitle,
            isPresented: Bindable(browser).isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                let ids = browser.takePendingDeletion()
                Task { await store.delete(ids) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The editable capture and its saved PNG will be removed from this device. This cannot be undone.")
        }
        .sheet(item: Bindable(browser).renaming) { model in
            LibraryRenameSheet(model: model, store: store)
        }
        .task { await store.reload() }
        .task { await VideoLibrary.shared.reload() }
    }

    @ViewBuilder
    private var content: some View {
        if browser.kind == .videos {
            LibraryVideosView(library: VideoLibrary.shared)
        } else if !store.hasLoaded {
            LibraryLoadingState()
        } else if store.summaries.isEmpty {
            LibraryQuickStart()
        } else if visible.isEmpty {
            LibraryNoResults(query: trimmedQuery) { store.query = "" }
        } else if browser.viewMode == .grid {
            LibraryGridView(items: visible, store: store, browser: browser)
        } else {
            LibraryListView(items: visible, store: store, browser: browser)
        }
    }

    @ViewBuilder
    private var errorToast: some View {
        if let message = store.errorMessage {
            LibraryToast(message: message) {
                store.errorMessage = nil
            }
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Status capsule at the bottom left, with any error toast above it. Lists and grids scroll beneath it.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            errorToast
            LibraryStatusBar(text: statusText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, LibraryLayout.contentPadding)
        .padding(.bottom, 12)
    }

    /// Hidden buttons carry the Command shortcuts; they stay in the hierarchy but take no clicks.
    private var shortcuts: some View {
        VStack {
            Button("Find") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
            Button("Select All") { selectAll() }
                .keyboardShortcut("a", modifiers: .command)
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func selectAll() {
        if searchFocused {
            NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil)
        } else if browser.kind == .screenshots {
            browser.selectAll(visibleIDs)
        }
    }

    @ToolbarContentBuilder
    private var libraryToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                browser.goBack()
            } label: {
                Label("Back", systemImage: "chevron.backward")
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(!browser.history.canGoBack)
            .help("Back (⌘[)")

            Button {
                browser.goForward()
            } label: {
                Label("Forward", systemImage: "chevron.forward")
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(!browser.history.canGoForward)
            .help("Forward (⌘])")
        }

        ToolbarItem(placement: .principal) {
            LibraryKindSwitch(browser: browser)
        }

        ToolbarItemGroup {
            LibraryLoadingIndicator(store: store)
            captureControls
        }
    }

    private var captureControls: some View {
        Group {
            Button {
                CaptureCoordinator.shared.start(.region)
            } label: {
                Label("Region", systemImage: "rectangle.dashed")
            }
            .help("Capture a region (⌃⇧2)")

            Button {
                CaptureCoordinator.shared.start(.window)
            } label: {
                Label("Window", systemImage: "macwindow")
            }
            .help("Capture a window (⌃⇧4)")

            Button {
                CaptureCoordinator.shared.start(.display)
            } label: {
                Label("Display", systemImage: "display")
            }
            .help("Capture the display under the pointer (⌃⇧3)")
        }
    }
}

struct LibraryLoadingIndicator: View {
    let store: LibraryStore

    var body: some View {
        if store.activeThumbnailLoads > 0 {
            ProgressView()
                .controlSize(.small)
                .help("Loading thumbnails")
        }
    }
}
