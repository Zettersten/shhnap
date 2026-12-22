import AppKit
import SwiftUI

/// Window chrome metrics, matched to the Windows editor (MainPage.xaml): a 36 pt top strip, a 28 pt footer,
/// 28 pt tool buttons with 6 pt corners, 24 pt footer glyphs, and 12 pt floating panels.
enum ChromeMetrics {
    static let stripHeight: CGFloat = 36
    static let footerHeight: CGFloat = 28
    static let buttonSize: CGFloat = 28
    static let footerButtonSize: CGFloat = 24
    /// The smallest hit target for any chrome control.
    static let minimumHitSize: CGFloat = 28
    static let buttonCorner: CGFloat = 6
    static let panelCorner: CGFloat = 12
    static let panelMargin: CGFloat = 12
    static let panelWidth: CGFloat = 252
    static let panelTop: CGFloat = 48
    static let panelBottom: CGFloat = 36
    static let toolbarTop: CGFloat = stripHeight + 12
    /// Room for the traffic-light buttons, which sit over the top strip's left end.
    static let trafficLightInset: CGFloat = 78
}

/// The main annotation toolbar: one glass capsule. The active tool is a solid Shnapp Blue pill, so glass never sits
/// on glass. Undo and redo sit in the top strip.
struct FloatingToolbar: View {
    let model: EditorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let toolGroups: [[EditorModel.Tool]] = [
        [.select],
        [.text, .step, .callout, .magnify],
        [.line, .arrow],
        [.rectangle, .ellipse, .shape],
        [.redact],
        [.crop],
    ]

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(Array(Self.toolGroups.enumerated()), id: \.offset) { index, group in
                    if index > 0 {
                        ToolbarSeparator()
                    }
                    ForEach(group) { tool in
                        ChromeIconButton(symbol: tool.symbol, help: tool.help, isActive: model.tool == tool,
                                         prominent: true) {
                            model.choose(tool)
                        }
                    }
                }

                ToolbarSeparator()

                ChromeIconButton(symbol: "plus.square.on.square", help: "Clone · ⌘D",
                                 isEnabled: !model.selectedEditableIDs.isEmpty) {
                    model.duplicateSelection()
                }
                ChromeIconButton(symbol: "square.stack.3d.down.right", help: "Flatten selection",
                                 isEnabled: !model.selectedEditableIDs.isEmpty) {
                    model.flattenSelection()
                }
                if model.document.crop != nil {
                    ChromeIconButton(symbol: "arrow.counterclockwise", help: "Reset crop") {
                        model.resetCrop()
                    }
                }

                ToolbarSeparator()

                ChromeIconButton(symbol: "trash", help: "Delete · Delete key",
                                 isEnabled: !model.selectedEditableIDs.isEmpty, tint: ShnappColor.error) {
                    model.deleteSelection()
                }
            }
            .padding(6)
            .editorGlass(in: Capsule())
        }
        .animation(reduceMotion ? nil : ShnappMotion.fast, value: model.tool)
    }
}

/// A square icon button with hover, press and focus states, and a tooltip with its shortcut.
/// The glyph is half the button's size: 14 pt on 28 pt buttons, 12 pt on 24 pt buttons. The hit area is never under 28 pt.
/// The active state is a subtle primary fill, or a solid primary pill with `prominent`.
struct ChromeIconButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = ChromeMetrics.buttonSize
    var isActive = false
    var isEnabled = true
    var prominent = false
    var tint: Color?
    var shortcut: KeyboardShortcut?
    let action: () -> Void

    @StateObject private var hover = HoverState()
    @FocusState private var isFocused: Bool

    private var hitSize: CGFloat {
        max(size, ChromeMetrics.minimumHitSize)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: ChromeMetrics.buttonCorner, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size / 2, weight: .regular))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background { pill }
                .frame(width: hitSize, height: hitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(ChromePressStyle())
        .focused($isFocused)
        .focusEffectDisabled()
        .editorFocusRing(isFocused, in: shape)
        .keyboardShortcut(shortcut)
        .disabled(!isEnabled)
        .help(help)
        .accessibilityLabel(accessibilityName)
        .onHover { hover.isHovered = $0 }
    }

    private var accessibilityName: String {
        help.components(separatedBy: " · ").first ?? help
    }

    private var foreground: Color {
        if !isEnabled {
            return ShnappColor.onSurfaceMuted
        }
        if isActive {
            return prominent ? ShnappColor.onPrimary : ShnappColor.primary
        }
        return tint ?? ShnappColor.onSurface
    }

    @ViewBuilder private var pill: some View {
        if isActive {
            shape.fill(prominent ? ShnappColor.primary : ShnappColor.primarySubtle)
        } else if hover.isHovered && isEnabled {
            shape.fill(ShnappColor.divider)
        }
    }
}

/// Pressed feedback for the chrome buttons: the glyph and its fill dim while the pointer is down.
private struct ChromePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Pointer hover for one control. Stored with @StateObject, because the Command Line Tools toolchain can't expand @State.
final class HoverState: ObservableObject {
    @Published var isHovered = false
}

struct ToolbarSeparator: View {
    var body: some View {
        Rectangle()
            .fill(ShnappColor.border)
            .frame(width: 1, height: 18)
    }
}

/// The bottom strip: capture date, canvas size and PNG size on the left, the info panel toggle in the centre,
/// and fit, zoom and full-screen controls on the right. Zoom calls the canvas viewport.
struct EditorFooter: View {
    let model: EditorModel

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 12) {
                metadata
                saveStatus
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ChromeIconButton(symbol: "info.circle", help: "Show or hide the options panel",
                             size: ChromeMetrics.footerButtonSize, isActive: model.inspectorVisible) {
                model.inspectorVisible.toggle()
            }

            zoomControls
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, ChromeMetrics.panelMargin)
        .frame(height: ChromeMetrics.footerHeight)
        .frame(maxWidth: .infinity)
        .editorGlass(in: Rectangle())
    }

    private var metadata: some View {
        let created = model.document.createdAt
        let day = created.formatted(.dateTime.month(.abbreviated).day().year())
        let time = created.formatted(.dateTime.hour().minute())
        let view = model.viewport
        let dimensions = "\(Int(view.width.rounded())) × \(Int(view.height.rounded())) px"
        let pngSize = model.exportPNGByteCount.map {
            ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
        } ?? "Saving…"
        return Text("\(day) · \(time)   ·   \(dimensions)   ·   PNG \(pngSize)")
            .font(ShnappFont.bodySmall)
            .foregroundStyle(ShnappColor.onSurfaceSecondary)
            .lineLimit(1)
            .fixedSize()
    }

    private var zoomControls: some View {
        HStack(spacing: 2) {
            if model.canvasView.canRecenter {
                ChromeIconButton(symbol: "scope", help: "Re-center canvas", size: ChromeMetrics.footerButtonSize) {
                    model.canvasView.recenter()
                }
            }
            ChromeIconButton(symbol: "arrow.up.left.and.down.right.magnifyingglass",
                             help: "Fit image in window · ⌘0", size: ChromeMetrics.footerButtonSize,
                             shortcut: KeyboardShortcut("0", modifiers: .command)) {
                model.canvasView.zoomToFit()
            }
            ChromeIconButton(symbol: "minus.magnifyingglass", help: "Zoom out · ⌘−",
                             size: ChromeMetrics.footerButtonSize,
                             shortcut: KeyboardShortcut("-", modifiers: .command)) {
                model.canvasView.zoomOut()
            }
            zoomMenu
            ChromeIconButton(symbol: "plus.magnifyingglass", help: "Zoom in · ⌘=",
                             size: ChromeMetrics.footerButtonSize,
                             shortcut: KeyboardShortcut("=", modifiers: .command)) {
                model.canvasView.zoomIn()
            }
            ChromeIconButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Toggle full screen · ⌃⌘F",
                             size: ChromeMetrics.footerButtonSize,
                             shortcut: KeyboardShortcut("f", modifiers: [.command, .control])) {
                NSApp.keyWindow?.toggleFullScreen(nil)
            }
        }
    }

    /// The label has a fixed width, so the strip doesn't shift when the percentage changes digits.
    private var zoomMenu: some View {
        Menu {
            Button("Fit canvas") { model.canvasView.zoomToFit() }
            Divider()
            ForEach(CanvasViewState.presets, id: \.self) { percent in
                Button("\(percent)%") { model.canvasView.setZoom(Double(percent)) }
            }
        } label: {
            Text("\(model.canvasView.zoomPercent)%")
                .font(ShnappFont.bodySmall)
                .monospacedDigit()
                .foregroundStyle(ShnappColor.onSurface)
                .frame(width: 44, alignment: .trailing)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .frame(width: 72, height: ChromeMetrics.minimumHitSize)
        .help("Canvas zoom. Choose a preset level.")
        .accessibilityLabel("Canvas zoom")
    }

    @ViewBuilder private var saveStatus: some View {
        switch model.saveState {
        case .saved:
            Text("Saved")
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
        case .saving:
            Text("Saving…")
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
        case .failed(let message):
            Text(message)
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.error)
                .lineLimit(1)
                .help("Your open shnapp remains in memory; try Copy or Save.")
        }
    }
}

/// A brief confirmation such as "Copied" or "Saved". The model clears it after a short delay.
struct ToastView: View {
    let message: String

    var body: some View {
        Label {
            Text(message)
                .font(ShnappFont.label)
                .foregroundStyle(ShnappColor.onSurface)
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(ShnappColor.success)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .editorGlass(in: Capsule())
    }
}
