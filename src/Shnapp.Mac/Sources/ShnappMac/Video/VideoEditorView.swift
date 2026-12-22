import AppKit
import SwiftUI

/// The video editor window. The preview runs full-bleed under floating glass: the tool strip across the top, the
/// properties panel at the right, and the transport at the bottom. The media rail, timeline and status line sit outside it.
struct VideoEditorView: View {
    @Bindable var model: VideoEditorModel
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if model.railVisible {
                    VideoMediaRail(model: model)
                        .frame(width: 210)
                    VideoDivider(axis: .vertical)
                }
                VStack(spacing: 0) {
                    VideoPreviewView(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .top) {
                            VideoTitleBar(model: model, addTransition: addTransitionAtSelection, export: chooseExport)
                        }
                        .overlay(alignment: .topTrailing) {
                            if model.propertiesVisible {
                                VideoPropertiesView(model: model)
                                    .frame(width: 252)
                                    .chromeGlass(RoundedRectangle(cornerRadius: ShnappRadius.lg))
                                    .padding(.top, 58)
                                    .padding(.trailing, 12)
                                    .padding(.bottom, 60)
                            }
                        }
                        .overlay(alignment: .bottom) {
                            VideoTransportBar(model: model)
                                .padding(.horizontal, 12)
                                .padding(.bottom, 12)
                        }
                    VideoDivider()
                    VideoTimelineView(model: model)
                        .frame(height: 240)
                }
            }
            VideoStatusBar(model: model)
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 8)
        }
        .frame(minWidth: 1024, minHeight: 720)
        .background(ShnappColor.surface)
        .tint(ShnappColor.primary)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { press in handleKey(press) }
        .overlay(alignment: .bottom) { notice }
        .task {
            focused = true
            model.showFrame()
        }
    }

    // MARK: Notices

    private var notice: some View {
        Group {
            if let progress = model.exportProgress {
                VideoNoticeView(message: "Exporting MP4 · \(Int(progress * 100))%", tone: .info, progress: progress)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            } else if let message = model.message {
                VideoNoticeView(message: message, tone: model.messageTone, onDismiss: { model.message = nil })
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                    .task(id: message) {
                        guard model.messageTone == .success else { return }
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { model.message = nil }
                    }
            }
        }
        .padding(.bottom, 50)
        .animation(ShnappMotion.fast, value: model.message)
        .animation(ShnappMotion.fast, value: model.exportProgress != nil)
    }

    // MARK: Actions

    private func chooseExport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "\(model.project.title).mp4"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.export(to: url)
    }

    /// Places a transition at the cut that follows the selected clip, if there is one.
    private func addTransitionAtSelection() {
        guard let selection = model.selection, let clip = model.clip(for: selection) else {
            model.notify("Select a clip that touches another clip to add a transition.", .info)
            return
        }
        for row in model.rows {
            if let cut = model.cuts(in: row).first(where: { $0.outgoing == clip.id }), cut.transition == nil {
                model.addTransition(at: cut)
                return
            }
        }
        model.notify("The selected clip has no touching clip after it on its track.", .info)
    }

    // MARK: Keyboard

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let shift = press.modifiers.contains(.shift)
        let control = press.modifiers.contains(.control) || press.modifiers.contains(.command)
        switch press.key {
        case .space:
            model.togglePlayback()
            return .handled
        case .leftArrow:
            model.step(frames: shift ? -5 : -1)
            return .handled
        case .rightArrow:
            model.step(frames: shift ? 5 : 1)
            return .handled
        case .home:
            model.seek(to: .zero)
            return .handled
        case .end:
            model.seek(to: model.duration)
            return .handled
        case .delete:
            model.deleteSelection(ripple: shift)
            return .handled
        case .escape:
            if model.selection != nil {
                model.selection = nil
            } else {
                model.railVisible = false
            }
            return .handled
        default:
            break
        }

        let key = press.characters.lowercased()
        if control {
            switch key {
            case "k": model.splitAtPlayhead()
            case "d": addTransitionAtSelection()
            case "t": model.addText()
            case "m": chooseExport()
            case "g" where shift: model.railVisible.toggle()
            case "z": shift ? model.redo() : model.undo()
            case "y": model.redo()
            case "v":
                guard let url = VideoPickers.pastedImageURL() else { return .ignored }
                model.addImage(from: url)
            default: return .ignored
            }
            return .handled
        }
        switch key {
        case "j": model.reverse()
        case "k": model.pause()
        case "l": model.play()
        case "i": model.setMarkIn()
        case "o": model.setMarkOut()
        case "s": model.snappingEnabled.toggle()
        case "+", "=": model.zoom(by: 1.25)
        case "-": model.zoom(by: 0.8)
        default: return .ignored
        }
        return .handled
    }
}
