import SwiftUI

/// The Library command row (Windows LibraryRoot header): search on the left, selection actions, then sort, size and view controls.
/// Every control is glass and shares one GlassEffectContainer, so the row reads as one group.
struct LibraryCommandBar: View {
    let browser: LibraryBrowserModel
    @Binding var query: String
    let searchFocused: FocusState<Bool>.Binding

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                LibrarySearchField(text: $query, focus: searchFocused)
                selectionActions
                sortMenu
                sizeMenu
                viewToggle
            }
        }
        .controlSize(.large)
        .tint(ShnappColor.primary)
        .padding(.horizontal, LibraryLayout.contentPadding)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var selectionActions: some View {
        if !browser.selection.isEmpty {
            Button("Clear") {
                browser.clearSelection()
            }
            .buttonStyle(.glass)
            .help("Clear selection (Esc)")
            Button(role: .destructive) {
                browser.requestDelete(Array(browser.selection))
            } label: {
                Label("Delete \(browser.selection.count)", systemImage: "trash")
            }
            .buttonStyle(.glass)
            .help("Delete the selected shnapps (Delete key)")
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: Bindable(browser.sort).key) {
                ForEach(LibrarySortKey.allCases) { key in
                    Text(key.label).tag(key)
                }
            }
            Picker("Order", selection: Bindable(browser.sort).descending) {
                Text("Descending").tag(true)
                Text("Ascending").tag(false)
            }
        } label: {
            Label(browser.sort.pillLabel, systemImage: "arrow.up.arrow.down")
        }
        .buttonStyle(.glass)
        .fixedSize()
        .help("Sort the library")
        .accessibilityLabel("Sort, \(browser.sort.pillLabel)")
    }

    private var sizeMenu: some View {
        Menu {
            Picker("Thumbnail size", selection: Bindable(browser).thumbnailSize) {
                ForEach(LibraryThumbnailSize.allCases) { size in
                    Text(size.title).tag(size)
                }
            }
        } label: {
            Text("Size")
        }
        .buttonStyle(.glass)
        .fixedSize()
        .disabled(browser.viewMode == .list)
        .opacity(browser.viewMode == .list ? 0.45 : 1)
        .help("Thumbnail size (grid view)")
        .accessibilityLabel("Thumbnail size")
    }

    private var viewToggle: some View {
        HStack(spacing: 2) {
            LibraryViewToggle(mode: .grid, symbol: "square.grid.2x2", help: "Grid view", browser: browser)
            LibraryViewToggle(mode: .list, symbol: "list.bullet", help: "List view", browser: browser)
        }
        .padding(2)
        .chromeGlass(Capsule())
    }
}

/// Text search for the Library in a glass capsule. The magnifier sits at the right end, as on Windows.
struct LibrarySearchField: View {
    @Binding var text: String
    let focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 8) {
            TextField("Search shnapps", text: $text)
                .textFieldStyle(.plain)
                .font(ShnappFont.body)
                .foregroundStyle(ShnappColor.onSurface)
                .focused(focus)
                .accessibilityLabel("Search library")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(ShnappColor.onSurfaceMuted)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
                .accessibilityHidden(true)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minWidth: 180, maxWidth: .infinity)
        .frame(height: 32)
        .chromeGlass(Capsule())
        .overlay {
            Capsule()
                .strokeBorder(ShnappColor.focusRing, lineWidth: 2)
                .opacity(focus.wrappedValue ? 1 : 0)
                .allowsHitTesting(false)
        }
        .contentShape(Capsule())
        .onTapGesture { focus.wrappedValue = true }
    }
}

/// A 28 pt grid or list segment inside the glass toggle capsule. The active one takes the primary tint.
private struct LibraryViewToggle: View {
    let mode: LibraryViewMode
    let symbol: String
    let help: String
    let browser: LibraryBrowserModel
    @FocusState private var isFocused: Bool

    var body: some View {
        let selected = browser.viewMode == mode
        Button {
            browser.viewMode = mode
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? ShnappColor.primary : ShnappColor.onSurfaceSecondary)
                .frame(width: 28, height: 28)
                .background(selected ? ShnappColor.primarySubtle : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused($isFocused)
        .shnappFocusRing(isFocused, cornerRadius: 14)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Screenshots or Videos, as a system segmented control in the window toolbar.
struct LibraryKindSwitch: View {
    let browser: LibraryBrowserModel

    var body: some View {
        Picker("Library", selection: Bindable(browser).kind) {
            ForEach(LibraryKind.allCases) { kind in
                Text(kind.label).tag(kind)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Show screenshots or videos")
    }
}
