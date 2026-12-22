import AppKit
import SwiftUI

/// The editor window's layout. The canvas fills the window. The top strip, tool bar, options panel, footer and toast float over it.
struct EditorView: View {
    let model: EditorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CanvasArea(model: model)
            .overlay(alignment: .top) {
                EditorTopBar(model: model)
            }
            .overlay(alignment: .top) {
                FloatingToolbar(model: model)
                    .padding(.top, ChromeMetrics.toolbarTop)
            }
            .overlay(alignment: .topTrailing) {
                if model.inspectorVisible {
                    InspectorView(model: model)
                        .padding(EdgeInsets(top: ChromeMetrics.panelTop, leading: 0,
                                            bottom: ChromeMetrics.panelBottom, trailing: ChromeMetrics.panelMargin))
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                if let message = model.toastMessage {
                    ToastView(message: message)
                        .padding(.bottom, ChromeMetrics.footerHeight + 12)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .bottom) {
                EditorFooter(model: model)
            }
            .ignoresSafeArea()
            .frame(minWidth: 1024, minHeight: 600)
            .background(ShnappColor.canvasBase)
            .animation(reduceMotion ? nil : ShnappMotion.standard, value: model.inspectorVisible)
            .animation(ShnappMotion.fast, value: model.toastMessage)
    }
}

/// The top strip floats without a bar of its own. Gallery and history sit on the left, after the traffic lights.
/// The title is centred in a glass capsule. Copy and Save PNG sit at the right. Empty strip space drags the window.
struct EditorTopBar: View {
    let model: EditorModel
    @FocusState private var titleFocused: Bool

    var body: some View {
        ZStack {
            WindowDragRegion()

            titleField

            HStack(spacing: 0) {
                leadingControls
                Spacer(minLength: 0)
                trailingControls
            }
            .padding(.leading, ChromeMetrics.trafficLightInset)
            .padding(.trailing, ChromeMetrics.panelMargin)
        }
        .frame(maxWidth: .infinity)
        .frame(height: ChromeMetrics.stripHeight)
    }

    private var titleField: some View {
        TextField("Title", text: Binding(
            get: { model.document.title },
            set: { model.rename($0) }))
            .textFieldStyle(.plain)
            .font(ShnappFont.labelLarge)
            .foregroundStyle(ShnappColor.onSurface)
            .multilineTextAlignment(.center)
            .focused($titleFocused)
            .padding(.horizontal, 12)
            .frame(width: 280, height: ChromeMetrics.minimumHitSize)
            .editorGlass(in: Capsule())
            .editorFocusRing(titleFocused, in: Capsule())
            .help("Rename shnapp")
            .accessibilityLabel("Title")
    }

    private var leadingControls: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 4) {
                glassIcon("photo.on.rectangle", help: "Show the gallery · ⌃⇧G", label: "Show gallery",
                          tint: model.showGallery ? ShnappColor.primary : nil,
                          shortcut: KeyboardShortcut("g", modifiers: [.control, .shift])) {
                    model.showGallery.toggle()
                }
                glassIcon("arrow.uturn.backward", help: "Undo · ⌘Z", label: "Undo", isEnabled: model.canUndo,
                          shortcut: KeyboardShortcut("z", modifiers: .command)) {
                    model.undo()
                }
                glassIcon("arrow.uturn.forward", help: "Redo · ⇧⌘Z", label: "Redo", isEnabled: model.canRedo,
                          shortcut: KeyboardShortcut("z", modifiers: [.command, .shift])) {
                    model.redo()
                }
            }
        }
    }

    private var trailingControls: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    model.copyImage()
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(ShnappFont.label)
                        .frame(height: ChromeMetrics.minimumHitSize)
                }
                .editorGlassButton()
                .help("Copy the flattened image · ⌘C")
                .accessibilityLabel("Copy image")

                Button {
                    model.exportImage()
                } label: {
                    Label("Save PNG", systemImage: "square.and.arrow.up")
                        .font(ShnappFont.label)
                        .frame(height: ChromeMetrics.minimumHitSize)
                }
                .editorGlassButton(prominent: true)
                .tint(ShnappColor.primary)
                .keyboardShortcut("e", modifiers: .command)
                .help("Save PNG to a location you choose · ⌘E")
                .accessibilityLabel("Save PNG")
            }
        }
    }

    private func glassIcon(_ symbol: String, help: String, label: String, isEnabled: Bool = true,
                           tint: Color? = nil, shortcut: KeyboardShortcut? = nil,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .regular))
                .frame(width: ChromeMetrics.buttonSize, height: ChromeMetrics.buttonSize)
        }
        .editorGlassButton()
        .buttonBorderShape(.circle)
        .tint(tint)
        .disabled(!isEnabled)
        .keyboardShortcut(shortcut)
        .help(help)
        .accessibilityLabel(label)
    }
}

/// Lets a drag on the strip's empty space move the window, as the native title bar did.
struct WindowDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView {
        DragView()
    }

    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }
}

/// A left-edge strip of other captures. Clicking one opens it in its own editor.
struct RecentShnappsStrip: View {
    let model: EditorModel

    var body: some View {
        let library = LibraryStore.shared
        let items = library.summaries.filter { $0.id != model.document.id }.prefix(40)
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(items)) { summary in
                    Button {
                        Task { await EditorWindowController.shared.open(id: summary.id) }
                    } label: {
                        VStack(spacing: 4) {
                            if let thumbnail = library.thumbnail(for: summary.id).image {
                                Image(decorative: thumbnail, scale: 1)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 96, height: 64)
                            } else {
                                Rectangle()
                                    .fill(ShnappColor.divider)
                                    .frame(width: 96, height: 64)
                            }
                            Text(summary.title)
                                .font(ShnappFont.labelSmall)
                                .foregroundStyle(ShnappColor.onSurfaceSecondary)
                                .lineLimit(1)
                                .frame(width: 96)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(summary.title)
                    .task(id: summary.modifiedAt) {
                        await library.loadThumbnail(for: summary)
                    }
                }
            }
            .padding(8)
        }
        .frame(width: 116)
        .background(ShnappColor.surface)
        .task {
            if library.summaries.isEmpty {
                await library.reload()
            }
        }
    }
}
