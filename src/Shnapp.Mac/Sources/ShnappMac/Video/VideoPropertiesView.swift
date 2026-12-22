import AppKit
import SwiftUI

/// Exact values for the selected clip: timing, position and size, crop shape, text style, audio gain, and transitions.
/// Every field writes through the model, so each change is one undoable step (typing and sliders share a step).
/// The panel is a glass card over the stage's right edge and closes with the Properties button in the tool strip.
/// Labels sit in one 96 pt column; pickers and text fields take the full row below their label.
struct VideoPropertiesView: View {
    let model: VideoEditorModel

    var body: some View {
        VStack(spacing: 0) {
            header
            VideoDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch model.selection {
                    case nil: projectInfo
                    case .segment(let id)?: baseClip(id)
                    case .overlay(let id)?: overlayClip(id)
                    case .image(let id)?: imageClip(id)
                    case .text(let id)?: textClip(id)
                    case .audio(let id)?: audioClip(id)
                    case .transition(let id)?: transitionPanel(id)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(heading)
                .font(ShnappFont.headlineSmall)
                .foregroundStyle(ShnappColor.onSurface)
                .lineLimit(1)
            Spacer(minLength: 8)
            VideoToolButton("sidebar.trailing", "Hide properties", size: 28, iconSize: 12, corner: 14) {
                model.propertiesVisible = false
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
    }

    private var heading: String {
        switch model.selection {
        case nil: "Project"
        case .segment?: "Recording clip"
        case .overlay?: "Video layer"
        case .image?: "Image"
        case .text?: "Text overlay"
        case .audio?: "Audio clip"
        case .transition?: "Transition"
        }
    }

    // MARK: Panels

    private var projectInfo: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Select a clip on the timeline or the preview to edit its properties.")
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VideoStackedField("Title") {
                VideoTextField(label: "Title", text: model.project.title) { value in
                    model.edit("Rename", coalesce: true) { try $0.rename(value) }
                }
            }
            VideoReadout(label: "Size", value: "\(model.project.width) × \(model.project.height)")
            VideoReadout(label: "Frame rate", value: "\(model.project.frameRate) fps")
            VideoReadout(label: "Length", value: VideoFormat.timecode(model.duration))
            VideoReadout(label: "Tracks", value: "\(model.rows.count)")
        }
    }

    private func baseClip(_ id: UUID) -> some View {
        guard let segment = model.project.videoSegments.first(where: { $0.id == id }) else { return AnyView(missing) }
        return AnyView(VStack(alignment: .leading, spacing: 10) {
            VideoReadout(label: "Start", value: VideoFormat.timecode(segment.start))
            VideoReadout(label: "Duration", value: VideoFormat.timecode(segment.duration))
            seconds("Fade in (s)", segment.fadeIn) { value in
                mutateSegment(id) { $0.fadeIn = value }
            }
            seconds("Fade out (s)", segment.fadeOut) { value in
                mutateSegment(id) { $0.fadeOut = value }
            }
            hint("Drag the clip's edges on the timeline to trim it.")
        })
    }

    private func overlayClip(_ id: UUID) -> some View {
        guard let overlay = model.project.videoOverlays.first(where: { $0.id == id }) else { return AnyView(missing) }
        return AnyView(VStack(alignment: .leading, spacing: 10) {
            seconds("Start (s)", overlay.start) { value in mutateOverlay(id) { $0.start = value } }
            VideoReadout(label: "Duration", value: VideoFormat.timecode(overlay.duration))
            subhead("Position and size")
            bounds(overlay.bounds) { rect in mutateOverlay(id) { $0.bounds = rect } }
            VideoStackedField("Video shape") {
                Picker("Video shape", selection: Binding(
                    get: { overlay.shape },
                    set: { model.applyCropShape($0, overlayID: id) })) {
                    ForEach(VideoOverlayShape.allCases, id: \.self) { shape in
                        Text(shape.videoName).tag(shape)
                    }
                }
                .labelsHidden()
            }
            actionButton("Reset source crop") { mutateOverlay(id) { $0.sourceCrop = nil } }
                .disabled(overlay.sourceCrop == nil)
            layerControls(id, kind: .overlay)
        })
    }

    private func imageClip(_ id: UUID) -> some View {
        guard let image = model.project.imageOverlays.first(where: { $0.id == id }) else { return AnyView(missing) }
        return AnyView(VStack(alignment: .leading, spacing: 10) {
            seconds("Start (s)", image.start) { value in mutateImage(id) { $0.start = value } }
            seconds("Duration (s)", image.duration) { value in mutateImage(id) { $0.duration = value } }
            subhead("Position and size")
            bounds(image.bounds) { rect in mutateImage(id) { $0.bounds = rect } }
            layerControls(id, kind: .image)
        })
    }

    private func textClip(_ id: UUID) -> some View {
        guard let text = model.project.textOverlays.first(where: { $0.id == id }) else { return AnyView(missing) }
        return AnyView(VStack(alignment: .leading, spacing: 10) {
            VideoStackedField("Caption") {
                VideoTextField(label: "Caption", text: text.text, lines: 1...4) { value in
                    guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    mutateText(id, coalesce: true) { $0.text = value }
                }
            }
            VideoStackedField("Font") {
                VideoTextField(label: "Font", text: text.fontFamily) { value in
                    guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    mutateText(id, coalesce: true) { $0.fontFamily = value }
                }
            }
            number("Size (px)", text.fontSize) { value in mutateText(id) { $0.fontSize = value } }
            HStack(spacing: 14) {
                Toggle("Bold", isOn: Binding(get: { text.bold }, set: { value in mutateText(id) { $0.bold = value } }))
                Toggle("Italic", isOn: Binding(get: { text.italic }, set: { value in mutateText(id) { $0.italic = value } }))
            }
            .toggleStyle(.checkbox)
            VideoStackedField("Align") {
                Picker("Alignment", selection: Binding(
                    get: { text.alignment },
                    set: { value in mutateText(id) { $0.alignment = value } })) {
                    Text("Left").tag(VideoTextAlignment.left)
                    Text("Center").tag(VideoTextAlignment.center)
                    Text("Right").tag(VideoTextAlignment.right)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            VideoFieldRow("Color") {
                ColorPicker("Text color", selection: Binding(
                    get: { swiftColor(text.color) },
                    set: { value in mutateText(id, coalesce: true) { $0.color = hex(value, withAlpha: false) } }))
                    .labelsHidden()
            }
            optionalColor("Background", text.backgroundColor, default: "#80000000") { value in
                mutateText(id) { $0.backgroundColor = value }
            }
            number("Padding (px)", text.padding) { value in mutateText(id) { $0.padding = value } }
            number("Corners (px)", text.cornerRadius) { value in mutateText(id) { $0.cornerRadius = value } }
            optionalColor("Border", text.borderColor, default: "#FFFFFFFF") { value in
                mutateText(id) { $0.borderColor = value }
            }
            number("Border (px)", text.borderThickness) { value in mutateText(id) { $0.borderThickness = value } }
            subhead("Timing")
            seconds("Start (s)", text.start) { value in mutateText(id) { $0.start = value } }
            seconds("Duration (s)", text.duration) { value in mutateText(id) { $0.duration = value } }
            subhead("Position and size")
            bounds(text.bounds) { rect in mutateText(id) { $0.bounds = rect } }
            layerControls(id, kind: .text)
        })
    }

    private func audioClip(_ id: UUID) -> some View {
        guard let segment = model.project.audioSegments.first(where: { $0.id == id }) else { return AnyView(missing) }
        return AnyView(VStack(alignment: .leading, spacing: 10) {
            VideoReadout(label: "Track", value: model.assetName(segment.assetId))
            seconds("Start (s)", segment.start) { value in mutateAudio(id) { $0.start = value } }
            VideoReadout(label: "Duration", value: VideoFormat.timecode(segment.duration))
            VideoFieldRow("Gain") {
                Text("\(Int(segment.gain * 100))%")
                    .font(ShnappFont.mono)
                    .foregroundStyle(ShnappColor.onSurface)
            }
            Slider(value: Binding(
                get: { segment.gain },
                set: { value in mutateAudio(id, coalesce: true) { $0.gain = value } }), in: 0...4)
                .accessibilityLabel("Gain")
            Toggle("Mute this clip", isOn: Binding(
                get: { segment.muted },
                set: { value in mutateAudio(id) { $0.muted = value } }))
                .toggleStyle(.checkbox)
        })
    }

    private func transitionPanel(_ id: UUID) -> some View {
        guard let transition = model.project.transitions.first(where: { $0.id == id }) else { return AnyView(missing) }
        return AnyView(VStack(alignment: .leading, spacing: 10) {
            VideoStackedField("Effect") {
                Picker("Effect", selection: Binding(
                    get: { transition.effect },
                    set: { value in
                        var copy = transition
                        copy.effect = value
                        model.updateTransition(copy)
                    })) {
                    ForEach(VideoTransitionEffect.allCases, id: \.self) { effect in
                        Text(effect.videoName).tag(effect)
                    }
                }
                .labelsHidden()
            }
            seconds("Duration (s)", transition.duration) { value in
                var copy = transition
                copy.duration = value
                model.updateTransition(copy)
            }
            hint("Centered on the cut between both clips")
            actionButton("Remove transition", role: .destructive) { model.removeTransition(id) }
        })
    }

    private var missing: some View {
        hint("This clip is no longer in the project.")
    }

    // MARK: Shared controls

    private enum LayerKind {
        case overlay
        case image
        case text
    }

    /// Stacking order is for video and image layers only; text layers keep their place, so only Remove is offered.
    private func layerControls(_ id: UUID, kind: LayerKind) -> some View {
        HStack(spacing: 6) {
            if kind != .text {
                VideoToolButton("chevron.up", "Move layer forward", size: 28, iconSize: 12) { model.moveLayer(id, direction: 1) }
                VideoToolButton("chevron.down", "Move layer backward", size: 28, iconSize: 12) { model.moveLayer(id, direction: -1) }
            }
            Spacer(minLength: 8)
            actionButton("Remove clip", role: .destructive) {
                model.selection = selectionFor(id, kind: kind)
                model.deleteSelection()
            }
        }
    }

    private func selectionFor(_ id: UUID, kind: LayerKind) -> VideoSelection {
        switch kind {
        case .overlay: .overlay(id)
        case .image: .image(id)
        case .text: .text(id)
        }
    }

    private func actionButton(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(title, role: role, action: action)
            .buttonStyle(.bordered)
            .controlSize(.small)
    }

    private func subhead(_ title: String) -> some View {
        Text(title)
            .font(ShnappFont.labelSmall)
            .foregroundStyle(ShnappColor.onSurfaceSecondary)
            .padding(.top, 4)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(ShnappFont.bodySmall)
            .foregroundStyle(ShnappColor.onSurfaceSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func bounds(_ rect: VideoRect, _ set: @escaping (VideoRect) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            number("Left (px)", rect.x) { value in set(VideoRect(x: value, y: rect.y, width: rect.width, height: rect.height)) }
            number("Top (px)", rect.y) { value in set(VideoRect(x: rect.x, y: value, width: rect.width, height: rect.height)) }
            number("Width (px)", rect.width) { value in set(VideoRect(x: rect.x, y: rect.y, width: max(1, value), height: rect.height)) }
            number("Height (px)", rect.height) { value in set(VideoRect(x: rect.x, y: rect.y, width: rect.width, height: max(1, value))) }
        }
    }

    private func number(_ label: String, _ current: Double, _ set: @escaping (Double) -> Void) -> some View {
        VideoFieldRow(label) {
            VideoNumberField(label: label, value: current, set: set)
        }
    }

    private func seconds(_ label: String, _ current: VideoTime, _ set: @escaping (VideoTime) -> Void) -> some View {
        number(label, current.seconds) { value in set(VideoTime(seconds: max(0, value))) }
    }

    private func optionalColor(_ label: String, _ current: String?, default fallback: String,
                               _ set: @escaping (String?) -> Void) -> some View {
        HStack(spacing: 8) {
            Toggle(label, isOn: Binding(get: { current != nil }, set: { on in set(on ? fallback : nil) }))
                .toggleStyle(.checkbox)
            Spacer(minLength: 8)
            if let current {
                ColorPicker(label, selection: Binding(
                    get: { swiftColor(current) },
                    set: { value in set(hex(value, withAlpha: true)) }))
                    .labelsHidden()
            }
        }
        .frame(minHeight: 28)
    }

    // MARK: Writes

    private func mutateSegment(_ id: UUID, _ change: (inout VideoSegment) -> Void) {
        guard var item = model.project.videoSegments.first(where: { $0.id == id }) else { return }
        change(&item)
        model.updateSegment(item)
    }

    private func mutateOverlay(_ id: UUID, _ change: (inout VideoOverlay) -> Void) {
        guard var item = model.project.videoOverlays.first(where: { $0.id == id }) else { return }
        change(&item)
        model.updateOverlay(item)
    }

    private func mutateImage(_ id: UUID, _ change: (inout VideoImageOverlay) -> Void) {
        guard var item = model.project.imageOverlays.first(where: { $0.id == id }) else { return }
        change(&item)
        model.updateImage(item)
    }

    private func mutateText(_ id: UUID, coalesce: Bool = false, _ change: (inout VideoTextOverlay) -> Void) {
        guard var item = model.project.textOverlays.first(where: { $0.id == id }) else { return }
        change(&item)
        model.updateText(item, coalesce: coalesce)
    }

    private func mutateAudio(_ id: UUID, coalesce: Bool = false, _ change: (inout VideoAudioSegment) -> Void) {
        guard var item = model.project.audioSegments.first(where: { $0.id == id }) else { return }
        change(&item)
        model.updateAudio(item, coalesce: coalesce)
    }

    // MARK: Colors

    private func swiftColor(_ hex: String) -> Color {
        guard let color = VideoColor.cgColor(hex) else { return .white }
        return Color(cgColor: color)
    }

    private func hex(_ color: Color, withAlpha: Bool) -> String {
        let converted = NSColor(color).usingColorSpace(.sRGB) ?? .white
        let red = Int((converted.redComponent * 255).rounded())
        let green = Int((converted.greenComponent * 255).rounded())
        let blue = Int((converted.blueComponent * 255).rounded())
        let alpha = Int((converted.alphaComponent * 255).rounded())
        if withAlpha {
            return String(format: "#%02X%02X%02X%02X", alpha, red, green, blue)
        }
        return String(format: "#%02X%02X%02X", red, green, blue)
    }
}
