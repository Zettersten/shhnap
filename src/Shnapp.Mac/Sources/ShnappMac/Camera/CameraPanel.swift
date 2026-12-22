import AVFoundation
import AppKit
import Observation
import SwiftUI

/// A floating camera preview with Take Photo and Cancel. Return takes the photo, Esc cancels, and closing the panel cancels.
@MainActor
final class CameraPanel: NSPanel, NSWindowDelegate {
    var onTake: (@MainActor () -> Void)?
    var onCancel: (@MainActor () -> Void)?

    private let model = CameraPanelModel()

    init(previewSession: AVCaptureSession) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 552, height: 440),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false)
        title = "Take a Camera Photo"
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        // The panel's SwiftUI shadow is drawn inside its padding, so the window shadow stays off.
        hasShadow = false
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        delegate = self
        buildContent(previewSession)
    }

    override var canBecomeKey: Bool { true }

    func setTaking(_ taking: Bool) {
        model.isTaking = taking
        model.status = taking ? "Taking photo…" : CameraPanelModel.idleStatus
    }

    func centerOnPointerScreen() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            center()
            return
        }
        setFrameOrigin(NSPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2))
    }

    func windowWillClose(_ notification: Notification) {
        onCancel?()
    }

    private func buildContent(_ previewSession: AVCaptureSession) {
        let content = CameraPanelView(
            model: model,
            preview: CameraPreview(session: previewSession),
            onTake: { [weak self] in self?.onTake?() },
            onCancel: { [weak self] in self?.onCancel?() })
        let hosting = NSHostingView(rootView: content)
        contentView = hosting
        setContentSize(hosting.fittingSize)
    }
}

@MainActor
@Observable
final class CameraPanelModel {
    static let idleStatus = "Position the camera, then take a photo."

    var status = CameraPanelModel.idleStatus
    var isTaking = false
}

struct CameraPanelView<Preview: View>: View {
    let model: CameraPanelModel
    let preview: Preview
    let onTake: () -> Void
    let onCancel: () -> Void

    @FocusState private var focus: Focus?

    private enum Focus {
        case take, cancel
    }

    var body: some View {
        GlassEffectContainer(spacing: ShnappSpacing.small) {
            VStack(alignment: .trailing, spacing: ShnappSpacing.medium) {
                VStack(alignment: .leading, spacing: ShnappSpacing.small) {
                    preview
                        .frame(width: 528, height: 340)
                        .clipShape(RoundedRectangle(cornerRadius: ShnappRadius.lg))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.status)
                            .font(ShnappFont.label)
                            .foregroundStyle(ShnappColor.onSurface)
                        Text("Return takes the photo, Esc cancels")
                            .font(ShnappFont.bodySmall)
                            .foregroundStyle(ShnappColor.onSurfaceSecondary)
                    }
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(ShnappSpacing.medium)
                .frame(width: 552, alignment: .leading)
                .shnappGlass(in: RoundedRectangle(cornerRadius: 20))

                HStack(spacing: ShnappSpacing.small) {
                    Button("Cancel", action: onCancel)
                        .shnappGlassButton()
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .keyboardShortcut(.cancelAction)
                        .disabled(model.isTaking)
                        .focused($focus, equals: .cancel)
                        .focusEffectDisabled()
                        .overlay(focusRing(for: .cancel))
                    Button("Take Photo", action: onTake)
                        .shnappGlassButton(prominent: true)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.isTaking)
                        .focused($focus, equals: .take)
                        .focusEffectDisabled()
                        .overlay(focusRing(for: .take))
                }
            }
            .padding(ShnappSpacing.medium)
        }
        .padding(24)
        .fixedSize()
    }

    private func focusRing(for target: Focus) -> some View {
        Capsule()
            .strokeBorder(ShnappColor.focusRing, lineWidth: 2)
            .padding(-3)
            .opacity(focus == target ? 1 : 0)
            .allowsHitTesting(false)
    }
}


/// Live preview layer with rounded corners. Used by the panel and by the Take Photo sheet.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> CameraPreviewView {
        CameraPreviewView(session: session)
    }

    func updateNSView(_ nsView: CameraPreviewView, context: Context) {}
}

final class CameraPreviewView: NSView {
    private let previewLayer: AVCaptureVideoPreviewLayer

    init(session: AVCaptureSession) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspect
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerRadius = ShnappRadius.lg
        layer?.masksToBounds = true
        layer?.addSublayer(previewLayer)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        previewLayer.frame = bounds
    }
}
