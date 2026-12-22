import SwiftUI

/// Liquid Glass for controls that float above content. Reduce Transparency swaps the glass for an opaque fill with a
/// 1 px border; Increase Contrast keeps the glass and adds the border.
struct ShnappGlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color? = nil
    var fallback: Color = ShnappColor.surfaceElevated
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(fallback, in: shape)
                .overlay(shape.strokeBorder(ShnappColor.border, lineWidth: 1))
        } else {
            content
                .glassEffect(glass, in: shape)
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(ShnappColor.onSurface, lineWidth: 1)
                    }
                }
        }
    }

    private var glass: Glass {
        guard let tint else { return .regular }
        return Glass.regular.tint(tint)
    }
}

extension View {
    func shnappGlass<S: InsettableShape>(in shape: S, tint: Color? = nil,
                                         fallback: Color = ShnappColor.surfaceElevated) -> some View {
        modifier(ShnappGlassSurface(shape: shape, tint: tint, fallback: fallback))
    }
}

/// Glass or solid button styles for floating controls. Reduce Transparency uses the bordered styles, which are opaque.
struct ShnappGlassButtonModifier: ViewModifier {
    var prominent = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            if prominent {
                content.buttonStyle(.borderedProminent)
            } else {
                content.buttonStyle(.bordered)
            }
        } else {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        }
    }
}

extension View {
    func shnappGlassButton(prominent: Bool = false) -> some View {
        modifier(ShnappGlassButtonModifier(prominent: prominent))
    }
}
