import SwiftUI

/// Liquid Glass for floating chrome: command rows, tool strips, transport and status lines, and panels over content.
/// Keep it off cards, thumbnails, text and timeline clips. With Reduce Transparency on, the glass becomes an opaque
/// elevated fill with a 1 pt border, so the control keeps a visible edge.
struct ChromeGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color?
    var interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(tint ?? ShnappColor.surfaceElevated, in: shape)
                .overlay(shape.strokeBorder(ShnappColor.border, lineWidth: 1))
        } else {
            content.glassEffect(glass, in: shape)
        }
    }

    private var glass: Glass {
        var value: Glass = .regular
        if let tint {
            value = value.tint(tint)
        }
        if interactive {
            value = value.interactive()
        }
        return value
    }
}

extension View {
    /// Liquid Glass on a floating control. `tint` marks the active or primary state only.
    func chromeGlass<S: InsettableShape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(ChromeGlass(shape: shape, tint: tint, interactive: interactive))
    }
}

/// Hover flag for custom controls. `@State` does not expand in this toolchain, so the flag lives in an observable holder.
@MainActor
final class ChromeHoverState: ObservableObject {
    @Published var isHovered = false
}
