import SwiftUI

/// Liquid Glass for editor chrome. Glass is for controls that float over the image, never for the image or text.
/// With Reduce Transparency on, glass becomes an opaque fill with a 1 px edge. Increase Contrast strengthens the edge.
struct EditorGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    var fallbackFill: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var edge: Color {
        contrast == .increased ? ShnappColor.borderStrong : ShnappColor.border
    }

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(fallbackFill, in: shape)
                .overlay(shape.strokeBorder(edge, lineWidth: 1))
        } else {
            content
                .glassEffect(.regular, in: shape)
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(edge, lineWidth: 1)
                    }
                }
        }
    }
}

/// Glass button styles, with bordered buttons in their place when Reduce Transparency is on.
struct EditorGlassButtonModifier: ViewModifier {
    let prominent: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            if prominent {
                content.buttonStyle(.borderedProminent)
            } else {
                content.buttonStyle(.bordered)
            }
        } else if prominent {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.glass)
        }
    }
}

extension View {
    /// Regular Liquid Glass in `shape`. `fallback` is the opaque fill used under Reduce Transparency.
    func editorGlass<S: InsettableShape>(in shape: S,
                                         fallback: Color = ShnappColor.surfaceElevated) -> some View {
        modifier(EditorGlassModifier(shape: shape, fallbackFill: fallback))
    }

    func editorGlassButton(prominent: Bool = false) -> some View {
        modifier(EditorGlassButtonModifier(prominent: prominent))
    }

    /// A 2 pt focus ring, shown while the control has keyboard focus.
    func editorFocusRing<S: InsettableShape>(_ isFocused: Bool, in shape: S) -> some View {
        overlay {
            shape
                .strokeBorder(ShnappColor.focusRing, lineWidth: 2)
                .opacity(isFocused ? 1 : 0)
        }
    }
}
