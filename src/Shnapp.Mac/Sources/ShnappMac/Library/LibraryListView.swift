import AppKit
import SwiftUI

enum LibraryListLayout {
    static let checkboxWidth: CGFloat = 28
    static let thumbnailWidth: CGFloat = 64
    static let thumbnailHeight: CGFloat = 40
    static let rowHeight: CGFloat = 64
    static let dateWidth: CGFloat = 160
    static let dimensionsWidth: CGFloat = 120
    static let sizeWidth: CGFloat = 80
}

struct LibraryListView: View {
    let items: [ShnappSummary]
    let store: LibraryStore
    let browser: LibraryBrowserModel

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { summary in
                        LibraryListRow(
                            summary: summary,
                            store: store,
                            browser: browser,
                            isLast: summary.id == items.last?.id
                        )
                    }
                }
            }
        }
        .background(ShnappColor.surface, in: RoundedRectangle(cornerRadius: ShnappRadius.lg))
        .overlay {
            RoundedRectangle(cornerRadius: ShnappRadius.lg)
                .strokeBorder(ShnappColor.border, lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: ShnappRadius.lg))
        .padding(.horizontal, LibraryLayout.contentPadding)
        .padding(.top, 4)
        .padding(.bottom, LibraryLayout.contentPadding)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: LibraryListLayout.checkboxWidth)
            Color.clear.frame(width: LibraryListLayout.thumbnailWidth)
            LibrarySortButton(title: "Title", key: .name, browser: browser)
                .frame(maxWidth: .infinity, alignment: .leading)
            LibrarySortButton(title: "Captured", key: .date, browser: browser)
                .frame(width: LibraryListLayout.dateWidth, alignment: .leading)
            LibrarySortButton(title: "Dimensions", key: .dimensions, browser: browser)
                .frame(width: LibraryListLayout.dimensionsWidth, alignment: .leading)
            LibrarySortButton(title: "Size", key: .fileSize, browser: browser)
                .frame(width: LibraryListLayout.sizeWidth, alignment: .trailing)
        }
        .padding(.horizontal, LibraryLayout.contentPadding)
        .frame(height: 36)
        .background(ShnappColor.surface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(ShnappColor.divider)
                .frame(height: 1)
        }
    }
}

struct LibrarySortButton: View {
    let title: String
    let key: LibrarySortKey
    let browser: LibraryBrowserModel
    @FocusState private var isFocused: Bool

    var body: some View {
        Button {
            browser.sort.choose(key)
        } label: {
            HStack(spacing: 4) {
                Text(title)
                if browser.sort.key == key {
                    Image(systemName: browser.sort.descending ? "chevron.down" : "chevron.up")
                        .font(.system(size: 9, weight: .bold))
                }
            }
            .font(ShnappFont.label)
            .foregroundStyle(browser.sort.key == key ? ShnappColor.onSurface : ShnappColor.onSurfaceSecondary)
            .padding(.horizontal, 4)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused($isFocused)
        .shnappFocusRing(isFocused, cornerRadius: ShnappRadius.sm)
    }
}

struct LibraryListRow: View {
    let summary: ShnappSummary
    let store: LibraryStore
    let browser: LibraryBrowserModel
    let isLast: Bool

    var body: some View {
        let selected = browser.selection.contains(summary.id)
        let hovered = browser.hoveredID == summary.id
        HStack(spacing: 12) {
            LibrarySelectionBox(name: summary.title, isSelected: selected, isHovered: hovered) {
                browser.toggle(summary.id)
            }
            .frame(width: LibraryListLayout.checkboxWidth)
            LibraryThumbnailView(thumbnail: store.thumbnail(for: summary.id), inset: 3)
                .frame(width: LibraryListLayout.thumbnailWidth, height: LibraryListLayout.thumbnailHeight)
            Text(summary.title)
                .font(ShnappFont.label)
                .foregroundStyle(ShnappColor.onSurface)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(LibraryFormat.date(summary.createdAt))
                .frame(width: LibraryListLayout.dateWidth, alignment: .leading)
            Text(LibraryFormat.dimensions(summary))
                .frame(width: LibraryListLayout.dimensionsWidth, alignment: .leading)
            Text(LibraryFormat.size(store.fileSizes[summary.id]))
                .frame(width: LibraryListLayout.sizeWidth, alignment: .trailing)
        }
        .font(ShnappFont.bodySmall)
        .foregroundStyle(ShnappColor.onSurfaceSecondary)
        .lineLimit(1)
        .padding(.horizontal, LibraryLayout.contentPadding)
        .frame(height: LibraryListLayout.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? ShnappColor.primarySubtle : (hovered ? ShnappColor.surfaceMuted : Color.clear))
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle()
                    .fill(ShnappColor.divider)
                    .frame(height: 1)
            }
        }
        .contentShape(Rectangle())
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
