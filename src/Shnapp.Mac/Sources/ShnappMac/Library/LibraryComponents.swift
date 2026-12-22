import SwiftUI

/// Shared Library chrome: selection checkboxes, thumbnail wells, the status capsule, toasts and focus rings.

/// Round checkbox from the Windows grid. Hover or selection shows a glass circle, tinted when selected.
/// Hidden checkboxes stay out of the hit test.
struct LibrarySelectionBox: View {
    let name: String
    let isSelected: Bool
    var isHovered = false
    var isVisible = true
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            ZStack {
                if isSelected || isHovered {
                    Color.clear
                        .frame(width: 24, height: 24)
                        .chromeGlass(Circle(), tint: isSelected ? ShnappColor.primary : nil, interactive: true)
                } else {
                    Circle()
                        .strokeBorder(ShnappColor.borderStrong, lineWidth: 1.5)
                        .frame(width: 24, height: 24)
                }
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(ShnappColor.onPrimary)
                }
            }
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isVisible ? 1 : 0)
        .allowsHitTesting(isVisible)
        .help(isSelected ? "Deselect (Space)" : "Select (Space)")
        .accessibilityLabel(isSelected ? "Deselect \(name)" : "Select \(name)")
    }
}

/// Checkerboard behind a thumbnail, using the editor stage's 18 pt tiles so transparent captures stay readable.
struct LibraryCheckerboard: View {
    private static let tile: CGFloat = 18

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ShnappColor.canvasBase))
            var tiles = Path()
            let columns = Int((size.width / Self.tile).rounded(.up))
            let rows = Int((size.height / Self.tile).rounded(.up))
            for row in 0..<rows {
                for column in stride(from: row % 2, to: columns, by: 2) {
                    tiles.addRect(CGRect(x: CGFloat(column) * Self.tile, y: CGFloat(row) * Self.tile,
                                         width: Self.tile, height: Self.tile))
                }
            }
            context.fill(tiles, with: .color(ShnappColor.canvasChecker))
        }
    }
}

/// Marks a video thumbnail, bottom right, with the Windows play badge colour.
struct LibraryPlayBadge: View {
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(ShnappColor.argb(0xFFFFFFFF))
            .frame(width: 18, height: 18)
            .background(ShnappColor.argb(0xB0101C36), in: Circle())
            .padding(4)
            .accessibilityHidden(true)
    }
}

/// Bottom status line as a glass capsule at the bottom left: "Ready to shnapp" or the shnapp count (Windows Status text).
struct LibraryStatusBar: View {
    let text: String

    var body: some View {
        Text(text)
            .font(ShnappFont.bodySmall)
            .foregroundStyle(ShnappColor.onSurfaceSecondary)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .frame(maxWidth: 420, alignment: .leading)
            .chromeGlass(Capsule())
            .accessibilityLabel(text)
    }
}

/// Error toast from DESIGN.md "Toasts": error surface, error text, dismiss button, 8 px radius.
/// It stays opaque so the message reads clearly over any content.
struct LibraryToast: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: ShnappSpacing.small) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(ShnappColor.error)
                .padding(.top, 1)
            Text(message)
                .font(ShnappFont.body)
                .foregroundStyle(ShnappColor.error)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(ShnappColor.error)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, ShnappSpacing.medium)
        .padding(.trailing, ShnappSpacing.small)
        .padding(.vertical, ShnappSpacing.small)
        .frame(maxWidth: 560)
        .background(ShnappColor.errorSurface, in: RoundedRectangle(cornerRadius: ShnappRadius.md))
        .overlay {
            RoundedRectangle(cornerRadius: ShnappRadius.md)
                .strokeBorder(ShnappColor.error.opacity(0.35), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
    }
}

extension View {
    /// A 2 px Shnapp Blue ring just outside the control, shown while it has keyboard focus.
    func shnappFocusRing(_ isFocused: Bool, cornerRadius: CGFloat = ShnappRadius.md) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: cornerRadius + 2)
                .strokeBorder(ShnappColor.focusRing, lineWidth: 2)
                .padding(-2)
                .opacity(isFocused ? 1 : 0)
                .allowsHitTesting(false)
        }
    }
}
