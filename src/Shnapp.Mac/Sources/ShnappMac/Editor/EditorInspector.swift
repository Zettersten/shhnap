import SwiftUI

/// The contextual panel for the active tool or the selection. It floats over the canvas as Liquid Glass, 252 pt wide,
/// and can be hidden from the footer.
struct InspectorView: View {
    let model: EditorModel

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: ChromeMetrics.panelCorner, style: .continuous)
    }

    var body: some View {
        ScrollView {
            InspectorContents(model: model)
        }
        .frame(width: ChromeMetrics.panelWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .clipShape(shape)
        .editorGlass(in: shape)
    }
}

struct InspectorContents: View {
    let model: EditorModel

    var body: some View {
        let style = model.styleSource
        let kind = model.primaryAnnotation?.kind ?? (model.tool.kind?.rawValue ?? "")
        VStack(alignment: .leading, spacing: 14) {
            header(kind: kind)

            if model.tool == .crop {
                cropSection
            } else if kind.isEmpty {
                selectGuide
            } else {
                styleControls(style: style, kind: kind)
            }

            if !model.selection.isEmpty, !model.selectedAnnotations.allSatisfy(\.isFlattened) {
                InspectorDivider()
                transformSection
            }

            if !model.selection.isEmpty {
                InspectorDivider()
                arrangeSection
            }
        }
        .padding(ChromeMetrics.panelMargin)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Header

    private func header(kind: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: activeTool?.symbol ?? "cursorarrow")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(ShnappColor.primary)
                    .frame(width: 20, height: 20)
                Text(headerTitle)
                    .font(ShnappFont.headlineSmall)
                    .foregroundStyle(ShnappColor.onSurface)
                    .lineLimit(1)
            }
            if let hint {
                Text(hint)
                    .font(ShnappFont.bodySmall)
                    .foregroundStyle(ShnappColor.onSurfaceSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var activeTool: EditorModel.Tool? {
        if let primary = model.primaryAnnotation, let known = AnnotationKind(rawValue: primary.kind) {
            return EditorModel.Tool.allCases.first { $0.kind == known }
        }
        return model.tool
    }

    private var headerTitle: String {
        if model.selection.count > 1 {
            return "\(model.selection.count) selected"
        }
        return activeTool?.title ?? "Select"
    }

    private var hint: String? {
        if model.selection.count > 1 {
            return "Drag or use arrows to move · Delete removes · Esc clears"
        }
        if !model.selection.isEmpty {
            return "Click markup to move it. Press Delete to remove it."
        }
        switch model.tool {
        case .select: return nil
        case .text: return "Click to type freely · Drag a fixed text box · Ctrl+Return finishes"
        case .step: return "Click to place the next numbered step"
        case .callout: return "Click a point in the image, then enter text. The numbered note will be arranged outside the image."
        case .magnify: return "Drag over the image to draw a lens · Shift makes it square. Adjust zoom and shape in this panel."
        case .line, .arrow: return "Drag a straight line. Hold Shift for horizontal or vertical."
        case .rectangle, .ellipse, .shape: return "Drag to draw a shape · Shift locks its proportions"
        case .redact: return "Drag to obscure an area · Shift makes it square · Cover fully masks; blur and pixelate soften detail"
        case .crop: return "Drag or enter a crop · Pick a ratio · Enter confirms · Esc cancels"
        }
    }

    /// Shown when Select is active with nothing chosen. Wording follows the Windows editor.
    private var selectGuide: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
            guideRow("Click", "Choose an element")
            guideRow("Drag", "Move it or resize with handles")
            guideRow("Arrows", "Nudge 1 px · Shift: 10 px")
        }
    }

    private func guideRow(_ label: String, _ text: String) -> some View {
        GridRow {
            Text(label)
                .font(ShnappFont.labelSmall)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
            Text(text)
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.onSurface)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Style

    @ViewBuilder
    private func styleControls(style: Annotation, kind: String) -> some View {
        let known = AnnotationKind(rawValue: kind)
        if known != nil, known != .image {
            ColorSwatchRow(title: "Color", selection: field(\.strokeArgb) { $0.strokeArgb = $1 })
        }

        if isKind(known, .rectangle, .ellipse, .shape, .redaction) {
            row("Fill") {
                Toggle("Fill", isOn: fillEnabled(style)).toggleStyle(.switch)
            }
            if style.fillArgb >> 24 != 0 {
                ColorSwatchRow(title: "Fill color", selection: field(\.fillArgb) { $0.fillArgb = $1 })
            }
        }

        if isKind(known, .rectangle, .ellipse, .shape) {
            row("Outline") {
                Toggle("Outline", isOn: outlineEnabled(style)).toggleStyle(.switch)
            }
            .disabled(known == .shape && !BasicShapes.isClosed(style.shapeKind))
            LabeledSlider(title: "Width", value: field(\.strokeWidth) { $0.strokeWidth = $1 }, range: 1...16)
        }

        if isKind(known, .shape) {
            row("Shape") {
                Picker("Shape", selection: field(\.shapeKind) { $0.shapeKind = $1 }) {
                    ForEach(BasicShapes.all, id: \.self) { name in
                        Text(name.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression))
                            .tag(name)
                    }
                }
            }
        }

        if isKind(known, .line, .arrow) {
            LabeledSlider(title: "Width", value: field(\.strokeWidth) { $0.strokeWidth = $1 }, range: 1...16)
            stacked("Pattern") {
                Picker("Pattern", selection: field(\.linePattern) { $0.linePattern = $1 }) {
                    Text("Solid").tag("Solid")
                    Text("Dashed").tag("Dashed")
                    Text("Dotted").tag("Dotted")
                }
                .pickerStyle(.segmented)
            }
            row("Start cap") {
                Picker("Start cap", selection: field(\.startCap) { $0.startCap = $1 }) {
                    capOptions
                }
            }
            row("End cap") {
                Picker("End cap", selection: field(\.endCap) { $0.endCap = $1 }) {
                    capOptions
                }
            }
        }

        if isKind(known, .redaction) {
            stacked("Mode") {
                Picker("Mode", selection: field(\.redactionMode) { $0.redactionMode = $1 }) {
                    Text("Cover").tag("Solid")
                    Text("Blur").tag("Blur")
                    Text("Pixelate").tag("Pixelate")
                }
                .pickerStyle(.segmented)
            }
        }

        if isKind(known, .magnify) {
            LabeledSlider(title: "Zoom", value: field(\.magnifyZoom) { $0.magnifyZoom = $1 },
                          range: 1.25...8, step: 0.25) { "\(Int(($0 * 100).rounded()))%" }
            stacked("Lens") {
                Picker("Lens", selection: field(\.magnifyShape) { $0.magnifyShape = $1 }) {
                    Text("Ellipse").tag("Ellipse")
                    Text("Rectangle").tag("Rectangle")
                }
                .pickerStyle(.segmented)
            }
        }

        if isKind(known, .step) {
            LabeledSlider(title: "Size", value: field(\.stepDiameter) { $0.stepDiameter = $1 }, range: 16...96)
            row("Label") {
                Picker("Label", selection: field(\.stepLabelFormat) { $0.stepLabelFormat = $1 }) {
                    Text("1, 2, 3").tag("Decimal")
                    Text("A, B, C").tag("UpperLetters")
                    Text("a, b, c").tag("LowerLetters")
                    Text("I, II, III").tag("UpperRoman")
                    Text("i, ii, iii").tag("LowerRoman")
                }
            }
            ColorSwatchRow(title: "Number color", selection: field(\.stepTextArgb) { $0.stepTextArgb = $1 })
            row("Restart numbering") {
                Toggle("Restart numbering", isOn: field(\.stepReset) { $0.stepReset = $1 }).toggleStyle(.switch)
            }
        }

        if isKind(known, .text, .callout) {
            LabeledSlider(title: "Font size", value: field(\.fontSize) { $0.fontSize = $1 }, range: 10...96)
            row("Bold") {
                Toggle("Bold", isOn: Binding(
                    get: { style.fontWeight >= 600 },
                    set: { on in model.editStyle { $0.fontWeight = on ? 700 : 400 } })).toggleStyle(.switch)
            }
            row("Italic") {
                Toggle("Italic", isOn: field(\.italic) { $0.italic = $1 }).toggleStyle(.switch)
            }
            InspectorActionButton(title: "Edit text", isEnabled: model.selection.count == 1) {
                model.editSelectedText()
            }
        }

        if isKind(known, .text) {
            stacked("Alignment") {
                Picker("Alignment", selection: field(\.textAlignment) { $0.textAlignment = $1 }) {
                    Text("Left").tag("Left")
                    Text("Center").tag("Center")
                    Text("Right").tag("Right")
                }
                .pickerStyle(.segmented)
            }
            row("Case") {
                Picker("Case", selection: field(\.textTransform) { $0.textTransform = $1 }) {
                    Text("As typed").tag("None")
                    Text("UPPERCASE").tag("Uppercase")
                    Text("lowercase").tag("Lowercase")
                    Text("Title Case").tag("TitleCase")
                }
            }
            LabeledSlider(title: "Letter spacing", value: field(\.textLetterSpacing) { $0.textLetterSpacing = $1 },
                          range: 0...20)
            LabeledSlider(title: "Line height (0 = auto)",
                          value: field(\.textLineHeight) { $0.textLineHeight = $1 }, range: 0...120)
            LabeledSlider(title: "Padding", value: field(\.textPadding) { $0.textPadding = $1 }, range: 0...64)
            row("Fixed width") {
                Toggle("Fixed width", isOn: Binding(
                    get: { style.textBoxWidth > 0 },
                    set: { on in model.editStyle { mark in
                        mark.textBoxWidth = on ? 240 : 0
                        if !on { mark.textBoxHeight = 0 }
                    } })).toggleStyle(.switch)
            }
            if style.textBoxWidth > 0 {
                LabeledSlider(title: "Width", value: field(\.textBoxWidth) { $0.textBoxWidth = max(48, $1) },
                              range: 48...1200)
                row("Fixed height") {
                    Toggle("Fixed height", isOn: Binding(
                        get: { style.textBoxHeight > 0 },
                        set: { on in model.editStyle { mark in
                            mark.textBoxHeight = on ? max(24, TextMetrics.size(for: mark).height) : 0
                        } })).toggleStyle(.switch)
                }
                if style.textBoxHeight > 0 {
                    LabeledSlider(title: "Height", value: field(\.textBoxHeight) { $0.textBoxHeight = max(24, $1) },
                                  range: 24...1200)
                    stacked("Vertical") {
                        Picker("Vertical", selection: field(\.textVerticalAlignment) { $0.textVerticalAlignment = $1 }) {
                            Text("Top").tag("Top")
                            Text("Middle").tag("Middle")
                            Text("Bottom").tag("Bottom")
                        }
                        .pickerStyle(.segmented)
                    }
                    row("Ellipsis when clipped") {
                        Toggle("Ellipsis when clipped", isOn: Binding(
                            get: { style.textTruncation == "EndEllipsis" },
                            set: { on in model.editStyle { $0.textTruncation = on ? "EndEllipsis" : "Clip" } })).toggleStyle(.switch)
                    }
                }
            }
            row("Border") {
                Toggle("Border", isOn: Binding(
                    get: { style.textBorderArgb >> 24 != 0 },
                    set: { on in model.editStyle { mark in
                        mark.textBorderArgb = on ? 0xFF1F2328 : 0
                        mark.textBorderWidth = on ? 2 : 0
                    } })).toggleStyle(.switch)
            }
            if style.textBorderArgb >> 24 != 0 {
                ColorSwatchRow(title: "Border color", selection: field(\.textBorderArgb) { $0.textBorderArgb = $1 })
                LabeledSlider(title: "Border width", value: field(\.textBorderWidth) { $0.textBorderWidth = $1 },
                              range: 1...24)
            }
            if model.editingTextID != nil {
                HStack(spacing: 6) {
                    Button("Bold") { model.toggleTextStyle(.bold) }
                    Button("Italic") { model.toggleTextStyle(.italic) }
                    Button("Underline") { model.toggleTextStyle(.underline) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(ShnappFont.label)
            }
        }

        if isKind(known, .callout) {
            ColorSwatchRow(title: "Text color", selection: field(\.calloutTextArgb) { $0.calloutTextArgb = $1 })
        }
    }

    @ViewBuilder private var capOptions: some View {
        Text("None").tag("None")
        Text("Open arrow").tag("OpenArrow")
        Text("Filled").tag("Triangle")
        Text("Circle").tag("Circle")
        Text("Diamond").tag("Diamond")
        Text("Bar").tag("Bar")
    }

    // MARK: Transform and arrange

    private var transformSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Transform")
            InspectorActionButton(title: "Flip Horizontally") { model.flipSelection(horizontal: true) }
            InspectorActionButton(title: "Flip Vertically") { model.flipSelection(horizontal: false) }
            LabeledSlider(title: "Rotation", value: field(\.rotationDegrees) {
                $0.rotationDegrees = ContentTransform.normalize($1)
            }, range: -180...180)
        }
    }

    private var arrangeSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionLabel("Arrange")
                .padding(.bottom, 6)
            InspectorActionButton(title: "Clone") { model.duplicateSelection() }
            InspectorActionButton(title: "Bring to Front") { model.bringToFront() }
            InspectorActionButton(title: "Send to Back") { model.sendToBack() }
            InspectorActionButton(title: "Flatten") { model.flattenSelection() }
            InspectorActionButton(title: "Delete", isDestructive: true) { model.deleteSelection() }
        }
    }

    // MARK: Crop

    private var cropSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Crop in pixels")
            if model.cropDraft == nil {
                Text("Drag or enter a crop · Pick a ratio · Enter confirms · Esc cancels")
                    .font(ShnappFont.bodySmall)
                    .foregroundStyle(ShnappColor.onSurfaceSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                cropField("X", .x)
                cropField("Y", .y)
            }
            HStack(spacing: 8) {
                cropField("Width", .width)
                cropField("Height", .height)
            }
            row("Lock proportions") {
                Toggle("Lock proportions", isOn: Binding(
                    get: { model.cropLockedRatio != nil },
                    set: { _ in model.toggleCropLock() })).toggleStyle(.switch)
            }
            HStack(spacing: 6) {
                Button("1:1") { model.setCropRatio(width: 1, height: 1) }
                Button("9:16") { model.setCropRatio(width: 9, height: 16) }
                Button("5:7") { model.setCropRatio(width: 5, height: 7) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .font(ShnappFont.label)
            HStack(spacing: 8) {
                Button("Apply crop") { model.applyCrop() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(ShnappColor.primary)
                    .disabled(model.cropDraft == nil)
                Button("Cancel") { model.cancelCrop() }
                    .buttonStyle(.bordered)
            }
            .controlSize(.small)
            .font(ShnappFont.label)
            InspectorActionButton(title: "Reset crop", isEnabled: model.document.crop != nil) {
                model.resetCrop()
            }
        }
    }

    private func cropField(_ title: String, _ field: EditorModel.CropField) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
            TextField(title, value: Binding(
                get: { cropValue(field) },
                set: { model.setCropField(field, to: $0) }), format: .number.precision(.fractionLength(0)))
                .textFieldStyle(.roundedBorder)
                .font(ShnappFont.body)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    private func cropValue(_ field: EditorModel.CropField) -> Double {
        let rect = model.cropRect
        switch field {
        case .x: return rect.x
        case .y: return rect.y
        case .width: return rect.width
        case .height: return rect.height
        }
    }

    // MARK: Layout helpers

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(ShnappFont.label)
            .foregroundStyle(ShnappColor.onSurfaceSecondary)
    }

    /// A label leading and a compact control trailing. Long labels wrap rather than truncate.
    private func row<Control: View>(_ title: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(ShnappFont.body)
                .foregroundStyle(ShnappColor.onSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
            control()
                .labelsHidden()
                .controlSize(.small)
        }
    }

    /// A label above a full-width control, for segmented pickers that need the whole panel width.
    private func stacked<Control: View>(_ title: String, @ViewBuilder _ control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(ShnappFont.body)
                .foregroundStyle(ShnappColor.onSurface)
            control()
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
        }
    }

    private func isKind(_ known: AnnotationKind?, _ kinds: AnnotationKind...) -> Bool {
        guard let known else { return false }
        return kinds.contains(known)
    }

    // MARK: Bindings

    /// Reads a field from the inspector's source mark and writes it to every selected mark.
    private func field<Value>(_ read: KeyPath<Annotation, Value>,
                              _ write: @escaping (inout Annotation, Value) -> Void) -> Binding<Value> {
        Binding(
            get: { model.styleSource[keyPath: read] },
            set: { value in model.editStyle { write(&$0, value) } })
    }

    private func fillEnabled(_ style: Annotation) -> Binding<Bool> {
        Binding(
            get: { style.fillArgb >> 24 != 0 },
            set: { on in
                model.editStyle { mark in
                    mark.fillArgb = on ? (mark.strokeArgb & 0x00FFFFFF) | 0x66000000 : 0
                    if !on {
                        mark.hideOutline = false
                    }
                }
            })
    }

    private func outlineEnabled(_ style: Annotation) -> Binding<Bool> {
        Binding(
            get: { !style.hideOutline },
            set: { on in
                model.editStyle { mark in
                    if !on, mark.fillArgb >> 24 == 0 {
                        mark.fillArgb = (mark.strokeArgb & 0x00FFFFFF) | 0x66000000
                    }
                    mark.hideOutline = !on
                }
            })
    }
}

/// The annotation palette as circular swatches, 28 pt apart so each hit target is 28 pt, with a custom colour well
/// at the title's trailing edge. The selected swatch has a 2 pt ring in Shnapp Blue.
struct ColorSwatchRow: View {
    let title: String
    let selection: Binding<UInt32>

    private static let names = ["Red", "Orange", "Yellow", "Green", "Blue", "Violet", "Black", "White"]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .font(ShnappFont.body)
                    .foregroundStyle(ShnappColor.onSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ColorPicker(title, selection: customColor, supportsOpacity: true)
                    .labelsHidden()
                    .help("Custom \(title.lowercased())")
                    .accessibilityLabel("Custom \(title.lowercased())")
            }
            HStack(spacing: 0) {
                ForEach(Array(zip(ShnappColor.annotationPalette, Self.names)), id: \.0) { pair in
                    swatch(pair.0, name: pair.1)
                }
            }
        }
    }

    private func swatch(_ value: UInt32, name: String) -> some View {
        let isSelected = selection.wrappedValue & 0xFFFFFF == value & 0xFFFFFF
        return Button {
            selection.wrappedValue = (value & 0xFFFFFF) | (selection.wrappedValue & 0xFF000000)
        } label: {
            Circle()
                .fill(Color(argb: value))
                .frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(ShnappColor.border, lineWidth: 1))
                .frame(width: 24, height: 24)
                .overlay(Circle().strokeBorder(isSelected ? ShnappColor.primary : .clear, lineWidth: 2))
                .frame(width: ChromeMetrics.minimumHitSize, height: ChromeMetrics.minimumHitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var customColor: Binding<Color> {
        Binding(
            get: { Color(argb: selection.wrappedValue) },
            set: { selection.wrappedValue = ArgbColor.argb(from: $0) })
    }
}

/// A full-width text action in the panel, with a hover fill and a focus ring. Destructive actions use the error colour.
struct InspectorActionButton: View {
    let title: String
    var isDestructive = false
    var isEnabled = true
    let action: () -> Void

    @StateObject private var hover = HoverState()
    @FocusState private var isFocused: Bool

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: ShnappRadius.md, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(ShnappFont.body)
                .foregroundStyle(isDestructive ? ShnappColor.error : ShnappColor.onSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .frame(height: ChromeMetrics.minimumHitSize)
                .background(hover.isHovered && isEnabled ? ShnappColor.divider : .clear, in: shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .focusEffectDisabled()
        .editorFocusRing(isFocused, in: shape)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
        .onHover { hover.isHovered = $0 }
    }
}

struct InspectorDivider: View {
    var body: some View {
        Rectangle()
            .fill(ShnappColor.divider)
            .frame(height: 1)
    }
}

/// A title and a live readout above a slider. The readout has a fixed width, so the row doesn't move as digits change.
struct LabeledSlider: View {
    let title: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    var step: Double = 1
    var display: ((Double) -> String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                    .font(ShnappFont.body)
                    .foregroundStyle(ShnappColor.onSurface)
                Spacer(minLength: 8)
                Text(display?(value.wrappedValue) ?? "\(Int(value.wrappedValue.rounded()))")
                    .font(ShnappFont.bodySmall)
                    .monospacedDigit()
                    .foregroundStyle(ShnappColor.onSurfaceSecondary)
                    .frame(width: 52, alignment: .trailing)
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.small)
                .tint(ShnappColor.primary)
                .accessibilityLabel(title)
        }
    }
}
