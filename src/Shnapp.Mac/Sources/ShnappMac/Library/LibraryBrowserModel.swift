import AppKit
import CoreGraphics
import Observation

enum LibraryViewMode: String, CaseIterable, Identifiable {
    case grid, list

    var id: String { rawValue }
}

enum LibraryThumbnailSize: String, CaseIterable, Identifiable {
    case small, medium, large, extraLarge

    var id: String { rawValue }

    /// Names and pixel widths follow the Windows Size menu.
    var title: String {
        switch self {
        case .small: "Small · 152 px"
        case .medium: "Medium · 224 px"
        case .large: "Large · 304 px"
        case .extraLarge: "Extra large · 384 px"
        }
    }

    /// Smallest grid cell width in points, matching the Windows presets. The grid stretches cells to fill the window.
    var minimumCardWidth: CGFloat {
        switch self {
        case .small: 152
        case .medium: 224
        case .large: 304
        case .extraLarge: 384
        }
    }
}

enum LibraryKind: String, CaseIterable, Identifiable {
    case screenshots, videos

    var id: String { rawValue }

    var label: String {
        switch self {
        case .screenshots: "Screenshots"
        case .videos: "Videos"
        }
    }
}

/// View state for the library window: layout, selection, delete and rename prompts, and navigation.
@MainActor
@Observable
final class LibraryBrowserModel {
    var viewMode: LibraryViewMode = .grid
    var thumbnailSize: LibraryThumbnailSize = .medium
    var kind: LibraryKind = .screenshots {
        didSet {
            guard kind != oldValue else { return }
            selection.removeAll()
            if !isNavigating {
                history.visit(.library(kind))
            }
        }
    }
    var selection: Set<UUID> = []
    var hoveredID: UUID?
    var isConfirmingDelete = false
    var renaming: LibraryRenameModel?
    private(set) var pendingDeletion: [UUID] = []
    let sort = LibrarySortModel()
    let history = LibraryHistory(initial: .library(.screenshots))
    @ObservationIgnored private var isNavigating = false

    func select(only id: UUID) {
        selection = [id]
    }

    /// Plain click selects one item; Command or Shift click adds or removes it, as in Finder.
    func click(_ id: UUID, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.command) || modifiers.contains(.shift) {
            toggle(id)
        } else {
            selection = [id]
        }
    }

    func toggle(_ id: UUID) {
        if !selection.insert(id).inserted {
            selection.remove(id)
        }
    }

    func selectAll(_ ids: [UUID]) {
        selection = Set(ids)
    }

    func clearSelection() {
        selection.removeAll()
    }

    /// Drops selected items that the current filter or a delete has hidden, so Delete never reaches an invisible item.
    func retainSelection(in ids: [UUID]) {
        let kept = selection.intersection(ids)
        if kept != selection {
            selection = kept
        }
    }

    func requestDelete(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        pendingDeletion = ids
        isConfirmingDelete = true
    }

    func takePendingDeletion() -> [UUID] {
        defer { pendingDeletion = [] }
        return pendingDeletion
    }

    func open(_ id: UUID) {
        history.visit(.shnapp(id))
        openEditor(id)
    }

    func goBack() {
        if let destination = history.back() {
            show(destination)
        }
    }

    func goForward() {
        if let destination = history.forward() {
            show(destination)
        }
    }

    private func show(_ destination: LibraryDestination) {
        switch destination {
        case .library(let chosen):
            isNavigating = true
            kind = chosen
            isNavigating = false
        case .shnapp(let id):
            openEditor(id)
        }
    }

    private func openEditor(_ id: UUID) {
        Task { await EditorWindowController.shared.open(id: id) }
    }
}
