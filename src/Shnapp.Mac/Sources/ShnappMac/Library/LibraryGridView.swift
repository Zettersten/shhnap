import SwiftUI

/// Measures the grid so arrow keys can move between rows by the number of columns on screen.
@MainActor
final class LibraryGridMetrics: ObservableObject {
    @Published var width: CGFloat = 0
}

struct LibraryGridView: View {
    let items: [ShnappSummary]
    let store: LibraryStore
    let browser: LibraryBrowserModel
    @FocusState private var focusedID: UUID?
    @StateObject private var metrics = LibraryGridMetrics()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: browser.thumbnailSize.minimumCardWidth), spacing: LibraryLayout.gridSpacing, alignment: .top)],
                    spacing: LibraryLayout.gridSpacing
                ) {
                    ForEach(items) { summary in
                        LibraryGridCell(summary: summary, store: store, browser: browser, focus: $focusedID)
                            .id(summary.id)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { metrics.width = $0 }
                .padding(.horizontal, LibraryLayout.contentPadding)
                .padding(.top, 4)
                .padding(.bottom, LibraryLayout.contentPadding)
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                moveFocus(press.key) { proxy.scrollTo($0, anchor: nil) }
            }
        }
    }

    /// Arrow keys step through the cards in reading order: left and right by one, up and down by one row.
    private func moveFocus(_ key: KeyEquivalent, scroll: (UUID) -> Void) -> KeyPress.Result {
        guard let current = focusedID, let index = items.firstIndex(where: { $0.id == current }) else { return .ignored }
        let spacing = LibraryLayout.gridSpacing
        let cell = browser.thumbnailSize.minimumCardWidth
        let columns = max(1, Int((metrics.width + spacing) / (cell + spacing)))
        var target = index
        switch key {
        case .leftArrow: target -= 1
        case .rightArrow: target += 1
        case .upArrow: target -= columns
        case .downArrow: target += columns
        default: return .ignored
        }
        guard items.indices.contains(target) else { return .handled }
        focusedID = items[target].id
        scroll(items[target].id)
        return .handled
    }
}

struct LibraryGridCell: View {
    let summary: ShnappSummary
    let store: LibraryStore
    let browser: LibraryBrowserModel
    let focus: FocusState<UUID?>.Binding
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let selected = browser.selection.contains(summary.id)
        let hovered = browser.hoveredID == summary.id
        let isFocused = focus.wrappedValue == summary.id
        let date = LibraryFormat.gridDate(summary.createdAt)
        let size = LibraryFormat.size(store.fileSizes[summary.id])
        VStack(alignment: .leading, spacing: 8) {
            LibraryThumbnailView(thumbnail: store.thumbnail(for: summary.id))
                .overlay(alignment: .bottomTrailing) {
                    LibrarySelectionBox(
                        name: summary.title,
                        isSelected: selected,
                        isHovered: hovered,
                        isVisible: selected || hovered || isFocused
                    ) {
                        browser.toggle(summary.id)
                    }
                    .padding(4)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.title)
                    .font(ShnappFont.label)
                    .foregroundStyle(ShnappColor.onSurface)
                    .lineLimit(1)
                Text("\(date) · \(LibraryFormat.gridDimensions(summary)) · \(size)")
                    .font(ShnappFont.bodySmall)
                    .foregroundStyle(ShnappColor.onSurfaceSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .padding(LibraryLayout.cardPadding)
        .background {
            RoundedRectangle(cornerRadius: ShnappRadius.lg)
                .fill(selected ? ShnappColor.primarySubtle : ShnappColor.surface)
                .shadow(color: .black.opacity(hovered ? 0.12 : 0), radius: 12, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: ShnappRadius.lg)
                .strokeBorder(selected ? ShnappColor.primary : ShnappColor.border, lineWidth: selected ? 2 : 1)
        }
        .shnappFocusRing(isFocused, cornerRadius: ShnappRadius.lg)
        .offset(y: hovered && !reduceMotion ? -2 : 0)
        .animation(ShnappMotion.fast, value: hovered)
        .animation(ShnappMotion.fast, value: selected)
        .contentShape(RoundedRectangle(cornerRadius: ShnappRadius.lg))
        .focusable()
        .focusEffectDisabled()
        .focused(focus, equals: summary.id)
        .onKeyPress(.space) {
            browser.toggle(summary.id)
            return .handled
        }
        .onKeyPress(.return) {
            browser.open(summary.id)
            return .handled
        }
        .onHover { inside in
            if inside {
                browser.hoveredID = summary.id
            } else if browser.hoveredID == summary.id {
                browser.hoveredID = nil
            }
        }
        .onTapGesture(count: 2) { browser.open(summary.id) }
        .onTapGesture { browser.click(summary.id, modifiers: NSEvent.modifierFlags) }
        .contextMenu {
            LibraryContextMenu(summary: summary, store: store, browser: browser)
        }
        .task(id: summary) { await store.loadThumbnail(for: summary) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(summary.title), \(LibraryFormat.date(summary.createdAt)), \(LibraryFormat.dimensions(summary))")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
