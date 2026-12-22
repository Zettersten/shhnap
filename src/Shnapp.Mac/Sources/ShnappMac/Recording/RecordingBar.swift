import AppKit
import SwiftUI

/// The floating recording bar near the top of the target's screen. Shnapp's own windows are excluded from recordings,
/// so the bar never appears in the video.
@MainActor
final class RecordingBarController {
    private let panel: NSPanel

    init(recorder: ScreenRecorder, screen: NSScreen) {
        let hosting = NSHostingView(rootView: RecordingBarView(recorder: recorder))
        let size = hosting.fittingSize
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The panel's own SwiftUI shadow is drawn inside the padding, so the window shadow stays off.
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = hosting
        let visible = screen.visibleFrame
        let top = visible.maxY + RecordingBarView.shadowInset - 12
        panel.setFrame(CGRect(x: visible.midX - size.width / 2, y: top - size.height,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func close() {
        panel.orderOut(nil)
    }
}

struct RecordingBarView: View {
    /// Transparent room around the panel so its shadow is not clipped by the window.
    static let shadowInset: CGFloat = 24

    let recorder: ScreenRecorder

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            RecordingBarContent(
                elapsed: recorder.elapsed,
                isPaused: recorder.state == .paused,
                sources: recorder.audioSources,
                onPauseToggle: {
                    if recorder.state == .paused {
                        recorder.resume()
                    } else {
                        recorder.pause()
                    }
                },
                onStop: { RecordingCoordinator.shared.stop() },
                onCancel: { RecordingCoordinator.shared.cancel() })
        }
        .padding(Self.shadowInset)
        .fixedSize()
    }
}

/// The bar for one state. It takes plain values, so each state can be rendered without a recorder.
struct RecordingBarContent: View {
    let elapsed: TimeInterval
    let isPaused: Bool
    let sources: [String]
    var onPauseToggle: () -> Void = {}
    var onStop: () -> Void = {}
    var onCancel: () -> Void = {}

    var body: some View {
        GlassEffectContainer(spacing: ShnappSpacing.small) {
            HStack(spacing: ShnappSpacing.small) {
                statusCapsule
                HStack(spacing: ShnappSpacing.small) {
                    RecordingIconButton(systemImage: isPaused ? "play.fill" : "pause.fill",
                                        label: isPaused ? "Resume recording" : "Pause recording",
                                        action: onPauseToggle)
                    RecordingIconButton(systemImage: "stop.fill", label: "Stop and save",
                                        isPrimary: true, action: onStop)
                    RecordingIconButton(systemImage: "xmark", label: "Cancel recording (Esc)", action: onCancel)
                }
            }
        }
        .fixedSize()
    }

    /// The red dot, the clock and the audio sources share one glass capsule. The controls beside it are separate glass
    /// circles in the same container, so no glass sits on glass.
    private var statusCapsule: some View {
        HStack(spacing: ShnappSpacing.small) {
            Circle()
                .fill(ShnappColor.annotationRed)
                .frame(width: 8, height: 8)
                .opacity(isPaused ? 0.4 : 1)
            Text(Self.clock(elapsed))
                .font(ShnappFont.mono.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(ShnappColor.onSurface)
            if isPaused {
                Text("Paused")
                    .font(ShnappFont.bodySmall)
                    .foregroundStyle(ShnappColor.onSurfaceSecondary)
            }
            ForEach(sources.isEmpty ? ["No audio"] : sources, id: \.self) { source in
                sourceLabel(source, selected: !sources.isEmpty)
            }
        }
        .padding(.horizontal, ShnappSpacing.medium)
        .frame(height: 32)
        .shnappGlass(in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private func sourceLabel(_ label: String, selected: Bool) -> some View {
        Label(label, systemImage: Self.symbol(forSource: label))
            .font(ShnappFont.labelSmall)
            .labelStyle(.titleAndIcon)
            .foregroundStyle(selected ? ShnappColor.onSurface : ShnappColor.onSurfaceSecondary)
    }

    private static func symbol(forSource label: String) -> String {
        switch label {
        case "Microphone": "mic.fill"
        case "Computer audio": "speaker.wave.2.fill"
        default: "speaker.slash.fill"
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }
}

private struct RecordingIconButton: View {
    let systemImage: String
    let label: String
    var isPrimary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonBorderShape(.circle)
        .shnappGlassButton(prominent: isPrimary)
        .tint(isPrimary ? ShnappColor.annotationRed : nil)
        .help(label)
        .accessibilityLabel(label)
    }
}
