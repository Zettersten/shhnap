import AppKit
import SwiftUI

/// Top tool strip as glass capsule groups over the stage: navigation and media, insert, edit and view on the left,
/// history and output on the right. Buttons are 28 pt with 14 pt glyphs. Tooltips carry the Windows shortcut hints.
struct VideoTitleBar: View {
    let model: VideoEditorModel
    let addTransition: () -> Void
    let export: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 8) {
                group {
                    tool("arrow.left", "Back to library · ⌘W") { NSApp.keyWindow?.performClose(nil) }
                    tool("photo.on.rectangle", "Media · Ctrl+Shift+G", isActive: model.railVisible) {
                        model.railVisible.toggle()
                    }
                }
                group {
                    tool("textformat", "Add text · Ctrl+T") { model.addText() }
                    tool("waveform", "Add audio track") { importAudio() }
                    tool("arrow.right.to.line", "Mark range start · I") { model.setMarkIn() }
                    tool("arrow.left.to.line", "Mark range end · O") { model.setMarkOut() }
                }
                group {
                    tool("scissors", "Cut marked range or selected clip · Shift+Delete") {
                        if model.markIn != nil, model.markOut != nil {
                            model.cutMarkedRange()
                        } else {
                            model.deleteSelection(ripple: true)
                        }
                    }
                    tool("square.split.2x1", "Split at playhead · Ctrl+K") { model.splitAtPlayhead() }
                    tool("rectangle.leadinghalf.filled", "Trim clip start to playhead") {
                        if let clip = selectedClip { model.trimClip(clip, leading: true, to: model.playhead) }
                    }
                    .disabled(!playheadInsideSelectedClip)
                    tool("rectangle.trailinghalf.filled", "Trim clip end to playhead") {
                        if let clip = selectedClip { model.trimClip(clip, leading: false, to: model.playhead) }
                    }
                    .disabled(!playheadInsideSelectedClip)
                    tool("arrow.left.arrow.right.square", "Transition at selected cut · Ctrl+D", action: addTransition)
                    tool(selectedAudioMuted ? "speaker.slash.fill" : "speaker.wave.2",
                         selectedAudioMuted ? "Unmute selected track" : "Mute selected track",
                         isActive: selectedAudioMuted) {
                        if let row = selectedAudioRow { model.toggleMute(row) }
                    }
                    .disabled(selectedAudioRow == nil)
                }
                group {
                    tool("scope", "Snapping · S", isActive: model.snappingEnabled) { model.snappingEnabled.toggle() }
                    tool("minus.magnifyingglass", "Zoom timeline out · -") { model.zoom(by: 0.8) }
                    tool("plus.magnifyingglass", "Zoom timeline in · +") { model.zoom(by: 1.25) }
                }

                Spacer(minLength: 8)

                group {
                    VideoTextField(label: "Project title", text: model.project.title) { value in
                        model.edit("Rename", coalesce: true) { try $0.rename(value) }
                    }
                    .frame(width: 220)
                }

                group {
                    tool("arrow.uturn.backward", "Undo · Ctrl+Z") { model.undo() }
                        .disabled(!model.canUndo)
                    tool("arrow.uturn.forward", "Redo · Ctrl+Y or Ctrl+Shift+Z") { model.redo() }
                        .disabled(!model.canRedo)
                }
                group {
                    tool("square.and.arrow.up", "Export MP4 · Ctrl+M", action: export)
                        .disabled(model.exportProgress != nil)
                    tool("sidebar.right", "Properties", isActive: model.propertiesVisible) {
                        model.propertiesVisible.toggle()
                    }
                }
            }
        }
        .tint(ShnappColor.primary)
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    /// One glass capsule holding a run of related buttons.
    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 2) {
            content()
        }
        .padding(2)
        .chromeGlass(Capsule())
    }

    private func tool(_ symbol: String, _ help: String, isActive: Bool = false,
                      action: @escaping () -> Void) -> some View {
        VideoToolButton(symbol, help, isActive: isActive, size: 28, iconSize: 14, corner: 14, action: action)
    }

    // MARK: Selection

    private var selectedClip: VideoTimelineClip? {
        guard let selection = model.selection else { return nil }
        return model.clip(for: selection)
    }

    private var playheadInsideSelectedClip: Bool {
        guard let clip = selectedClip else { return false }
        return model.playhead > clip.start && model.playhead < clip.end
    }

    /// The audio track of the selected clip, when that clip is audio.
    private var selectedAudioRow: UUID? {
        guard let clip = selectedClip, clip.kind == .audio else { return nil }
        return clip.rowID
    }

    private var selectedAudioMuted: Bool {
        guard let row = selectedAudioRow else { return false }
        return model.project.audioSegments.filter { $0.assetId == row }.allSatisfy(\.muted)
    }

    private func importAudio() {
        if let url = VideoPickers.chooseFile(["wav", "mp3", "flac", "m4a", "aac", "aiff"], prompt: "Import") {
            model.importAudio(from: url)
        }
    }
}
