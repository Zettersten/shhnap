import AppKit
import SwiftUI

/// Shnapp design tokens from DESIGN.md. Colors are 0xAARRGGBB, matching Core.
/// Dark variants follow the Windows dark-mode roles in DESIGN.md.

enum ShnappColor {
    static func argb(_ value: UInt32) -> Color {
        Color(.sRGB,
              red: Double((value >> 16) & 0xFF) / 255,
              green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255,
              opacity: Double(value >> 24) / 255)
    }

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let value = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                           green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255,
                           alpha: CGFloat(value >> 24) / 255)
        })
    }

    // Interaction
    static let primary = adaptive(light: 0xFF0A84FF, dark: 0xFF3D9BFF)
    static let primaryHover = adaptive(light: 0xFF0878EA, dark: 0xFF5AA9FF)
    static let primaryPressed = adaptive(light: 0xFF0668CC, dark: 0xFF2F8BF0)
    static let primarySubtle = adaptive(light: 0xFFEAF4FF, dark: 0x330A84FF)
    static let primaryContainer = adaptive(light: 0xFFD9ECFF, dark: 0x4D0A84FF)
    static let onPrimary = argb(0xFFFFFFFF)

    static let accentCyan = argb(0xFF35C8FF)
    static let accentViolet = argb(0xFF7C5CFF)
    static let accentVioletSoft = adaptive(light: 0xFFEEE9FF, dark: 0x337C5CFF)

    // Surfaces
    static let surface = adaptive(light: 0xFFFFFFFF, dark: 0xFF171A1F)
    static let surfaceMuted = adaptive(light: 0xFFF7F9FC, dark: 0xFF1B1F25)
    static let surfaceElevated = adaptive(light: 0xFFFFFFFF, dark: 0xFF20242A)
    static let surfaceOverlay = adaptive(light: 0xEBFFFFFF, dark: 0xEB20242A)

    // Text
    static let onSurface = adaptive(light: 0xFF1B1F24, dark: 0xFFF7F9FB)
    static let onSurfaceSecondary = adaptive(light: 0xFF5C6672, dark: 0xFFA7AFBA)
    static let onSurfaceMuted = adaptive(light: 0xFF7D8792, dark: 0xFF7E8794)

    // Lines
    static let border = adaptive(light: 0xFFDDE2E8, dark: 0xFF343B44)
    static let borderStrong = adaptive(light: 0xFFC5CBD3, dark: 0xFF5A6470)
    static let divider = adaptive(light: 0xFFE8EBEF, dark: 0xFF2A2F36)

    // Status
    static let success = adaptive(light: 0xFF16803C, dark: 0xFF4ADE80)
    static let successSurface = adaptive(light: 0xFFE9F7EE, dark: 0x3316803C)
    static let warning = adaptive(light: 0xFF9A6700, dark: 0xFFFBBF24)
    static let warningSurface = adaptive(light: 0xFFFFF4CE, dark: 0x339A6700)
    static let error = adaptive(light: 0xFFC42B1C, dark: 0xFFFF6B5E)
    static let errorSurface = adaptive(light: 0xFFFDECEC, dark: 0x33C42B1C)
    static let info = adaptive(light: 0xFF0067C0, dark: 0xFF60A5FA)
    static let infoSurface = adaptive(light: 0xFFE8F3FC, dark: 0x330067C0)

    // Canvas stage (Windows ShnappCanvasBrush / ShnappCheckerAccentBrush)
    static let canvasBase = adaptive(light: 0xFFF1F5FB, dark: 0xFF0D1930)
    static let canvasChecker = adaptive(light: 0xFFE2EAF5, dark: 0xFF1B2B49)

    // Frosted floating panels (Windows ShnappInspectorAcrylicBrush / ShnappImageChromeBrush tints)
    static let panelTint = adaptive(light: 0x8CDDEBFF, dark: 0x85203D65)
    static let chromeTint = adaptive(light: 0x8CF0F5FC, dark: 0x85101C36)

    // Capture
    static let captureMask = argb(0x6B000000)
    static let captureSelection = argb(0xFFFFFFFF)
    static let captureHandle = primary
    static let captureDimensionBackground = argb(0xE0111418)
    static let captureDimensionText = argb(0xFFFFFFFF)
    static let selectionFill = argb(0x240A84FF)
    static let selectionStroke = primary
    static let focusRing = primary

    // Annotation palette
    static let annotationRed = argb(0xFFE5484D)
    static let annotationOrange = argb(0xFFF59E0B)
    static let annotationYellow = argb(0xFFEAB308)
    static let annotationGreen = argb(0xFF22C55E)
    static let annotationBlue = argb(0xFF0A84FF)
    static let annotationViolet = argb(0xFF7C5CFF)
    static let annotationBlack = argb(0xFF111418)
    static let annotationWhite = argb(0xFFFFFFFF)
    static let redactionSolid = argb(0xFF111418)

    /// The five-color palette offered by the inspector, in Windows order.
    static let annotationPalette: [UInt32] = [
        0xFFE5484D, 0xFFF59E0B, 0xFFEAB308, 0xFF22C55E,
        0xFF0A84FF, 0xFF7C5CFF, 0xFF111418, 0xFFFFFFFF,
    ]
}

enum ShnappFont {
    static let displayLarge = Font.system(size: 40, weight: .bold)
    static let displayMedium = Font.system(size: 32, weight: .bold)
    static let headlineLarge = Font.system(size: 28, weight: .semibold)
    static let headlineMedium = Font.system(size: 22, weight: .semibold)
    static let headlineSmall = Font.system(size: 18, weight: .semibold)
    static let bodyLarge = Font.system(size: 16, weight: .regular)
    static let body = Font.system(size: 14, weight: .regular)
    static let bodySmall = Font.system(size: 12, weight: .regular)
    static let labelLarge = Font.system(size: 14, weight: .semibold)
    static let label = Font.system(size: 12, weight: .semibold)
    static let labelSmall = Font.system(size: 11, weight: .semibold)
    static let mono = Font.system(size: 11, weight: .regular, design: .monospaced)
}

enum ShnappRadius {
    static let xs: CGFloat = 2
    static let sm: CGFloat = 4
    static let md: CGFloat = 8
    static let lg: CGFloat = 12
    static let xl: CGFloat = 16
    static let xxl: CGFloat = 24
}

enum ShnappSpacing {
    static let micro: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let window: CGFloat = 20
    static let section: CGFloat = 24
    static let wide: CGFloat = 32
}

enum ShnappMotion {
    static let fast = Animation.easeOut(duration: 0.12)
    static let standard = Animation.easeOut(duration: 0.2)
}

extension View {
    /// Floating panel: elevated surface, 1 px border, soft shadow (DESIGN.md "Floating controls").
    func shnappPanel(cornerRadius: CGFloat = ShnappRadius.lg) -> some View {
        background(ShnappColor.surfaceElevated, in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(ShnappColor.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.16), radius: 20, y: 6)
    }
}

/// Brand artwork shipped in the app bundle's Resources folder by scripts/build-app.sh.
enum ShnappBrand {
    /// Monochrome template for the menu bar. Tinted by macOS, so it adapts to light and dark menu bars.
    static var menuBarImage: NSImage {
        let image = NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Shnapp") ?? NSImage()
        image.isTemplate = true
        return image
    }

    /// Full-colour logo for empty states and about panels.
    static var logo: NSImage? {
        NSImage(named: "ShnappLogo")
    }
}
