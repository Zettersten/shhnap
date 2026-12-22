import SwiftUI

/// Shared chrome for the video editor. Floating controls use Liquid Glass through `chromeGlass` from the Library folder;
/// content (clips, lanes, fields) stays flat.

struct VideoDivider: View {
    var axis: Axis = .horizontal

    var body: some View {
        Rectangle()
            .fill(ShnappColor.divider)
            .frame(width: axis == .vertical ? 1 : nil, height: axis == .horizontal ? 1 : nil)
    }
}

/// Icon-only control. Hover and pressed feedback come from the style; the active state shows the primary tint.
/// The focus ring is drawn here because the editor disables the system one.
struct VideoToolButton: View {
    let symbol: String
    let help: String
    let isActive: Bool
    let size: CGFloat
    let iconSize: CGFloat
    let corner: CGFloat
    let action: () -> Void

    @FocusState private var focused: Bool
    @StateObject private var hover = ChromeHoverState()

    init(_ symbol: String, _ help: String, isActive: Bool = false, size: CGFloat = 28, iconSize: CGFloat = 14,
         corner: CGFloat = ShnappRadius.md, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.isActive = isActive
        self.size = size
        self.iconSize = iconSize
        self.corner = corner
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .regular))
        }
        .buttonStyle(VideoIconButtonStyle(isActive: isActive, isHovered: hover.isHovered, size: size, corner: corner))
        .overlay(RoundedRectangle(cornerRadius: corner)
            .strokeBorder(ShnappColor.focusRing, lineWidth: 2)
            .opacity(focused ? 1 : 0)
            .allowsHitTesting(false))
        .onHover { hover.isHovered = $0 }
        .focused($focused)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

struct VideoIconButtonStyle: ButtonStyle {
    let isActive: Bool
    let isHovered: Bool
    let size: CGFloat
    var corner: CGFloat = ShnappRadius.md

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isActive ? ShnappColor.primary : ShnappColor.onSurfaceSecondary)
            .frame(width: size, height: size)
            .background(fill(pressed: configuration.isPressed), in: RoundedRectangle(cornerRadius: corner))
            .contentShape(RoundedRectangle(cornerRadius: corner))
            .opacity(isEnabled ? 1 : 0.4)
    }

    private func fill(pressed: Bool) -> Color {
        if isActive { return ShnappColor.primarySubtle }
        if pressed { return ShnappColor.onSurface.opacity(0.16) }
        return isHovered ? ShnappColor.onSurface.opacity(0.08) : .clear
    }
}

/// Numeric field for timing and position. System rounded border, 28 pt high, right-aligned digits.
struct VideoNumberField: View {
    let label: String
    let value: Double
    let set: (Double) -> Void

    var body: some View {
        TextField(label, value: Binding(get: { value }, set: { set($0) }),
                  format: .number.precision(.fractionLength(0...2)))
            .textFieldStyle(.roundedBorder)
            .font(ShnappFont.body)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .frame(width: 88, height: 28)
            .accessibilityLabel(label)
    }
}

/// Single-line or short multi-line text field, full width of its row.
struct VideoTextField: View {
    let label: String
    let text: String
    var lines: ClosedRange<Int> = 1...1
    let set: (String) -> Void

    var body: some View {
        TextField(label, text: Binding(get: { text }, set: { set($0) }), axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .font(ShnappFont.body)
            .lineLimit(lines)
            .frame(minHeight: 28)
            .accessibilityLabel(label)
    }
}

/// A label in a fixed 96 pt column on the left and the control on the right. Used for numbers, colours and readouts.
struct VideoFieldRow<Content: View>: View {
    static var labelWidth: CGFloat { 96 }

    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(label)
                .font(ShnappFont.body)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
                .lineLimit(1)
                .frame(width: Self.labelWidth, alignment: .leading)
            content
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(minHeight: 28)
    }
}

/// A label above a control at full row width, for text, pickers and segmented choices that need the whole row.
struct VideoStackedField<Content: View>: View {
    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(ShnappFont.body)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
                .lineLimit(1)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Read-only value, set in the monospace face when it is a timecode or a size.
struct VideoReadout: View {
    let label: String
    let value: String

    var body: some View {
        VideoFieldRow(label) {
            Text(value)
                .font(ShnappFont.mono)
                .foregroundStyle(ShnappColor.onSurface)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// Transient message for export progress, results and recoverable errors, as a glass capsule over the stage.
struct VideoNoticeView: View {
    let message: String
    let tone: VideoNoticeTone
    var progress: Double? = nil
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                Text(message)
                    .font(ShnappFont.body)
                    .foregroundStyle(ShnappColor.onSurface)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let onDismiss {
                    VideoToolButton("xmark", "Dismiss", size: 28, iconSize: 11, corner: 14, action: onDismiss)
                }
            }
            if let progress {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ShnappColor.primarySubtle)
                        Capsule().fill(ShnappColor.primary)
                            .frame(width: geometry.size.width * min(max(progress, 0), 1))
                    }
                }
                .frame(height: 4)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .frame(width: 360)
        .chromeGlass(RoundedRectangle(cornerRadius: ShnappRadius.lg))
    }

    private var symbol: String {
        switch tone {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .failure: "exclamationmark.triangle.fill"
        }
    }

    private var accent: Color {
        switch tone {
        case .info: ShnappColor.primary
        case .success: ShnappColor.success
        case .failure: ShnappColor.error
        }
    }
}

extension VideoTransitionEffect {
    var videoName: String {
        switch self {
        case .fade: "Fade"
        case .dipToBlack: "Dip to black"
        case .dipToWhite: "Dip to white"
        case .slideLeft: "Slide left"
        case .slideRight: "Slide right"
        case .slideUp: "Slide up"
        case .slideDown: "Slide down"
        case .zoomIn: "Zoom in"
        case .zoomOut: "Zoom out"
        }
    }

    /// SF Symbol for the transition marker on the timeline, matching the Windows marker glyphs.
    var videoSymbol: String {
        switch self {
        case .fade: "circle.lefthalf.filled"
        case .dipToBlack: "moon.fill"
        case .dipToWhite: "sun.max.fill"
        case .slideLeft: "arrow.left"
        case .slideRight: "arrow.right"
        case .slideUp: "arrow.up"
        case .slideDown: "arrow.down"
        case .zoomIn: "plus.magnifyingglass"
        case .zoomOut: "minus.magnifyingglass"
        }
    }
}

extension VideoOverlayShape {
    var videoName: String {
        switch self {
        case .rectangle: "Original rectangle"
        case .square: "Square · 1:1"
        case .circle: "Circle · 1:1"
        case .squircle: "Squircle · 1:1"
        case .oval: "Oval"
        case .roundedRectangle: "Rounded rectangle"
        }
    }
}

enum VideoFormat {
    /// Minutes, seconds and hundredths, as the editor shows a playhead or clip time.
    static func timecode(_ time: VideoTime) -> String {
        let total = max(0, time.seconds)
        let minutes = Int(total) / 60
        return String(format: "%02d:%05.2f", minutes, total - Double(minutes * 60))
    }

    /// Whole minutes and seconds, as the transport and status line show a length (00:08).
    static func clock(_ time: VideoTime) -> String {
        let total = Int(max(0, time.seconds).rounded(.down))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func frameNumber(_ time: VideoTime, frameRate: Int) -> Int {
        Int((time.seconds * Double(frameRate)).rounded())
    }
}
