import AppKit
import SwiftUI

/// Time ruler, one lane per track, clip drags that snap, and transition markers at cuts.
/// Drags keep their preview in the model until release, so each one is a single undoable edit.
struct VideoTimelineView: View {
    let model: VideoEditorModel

    private let labelWidth: CGFloat = 192
    private let rowHeight: CGFloat = 32
    private let rulerHeight: CGFloat = 24
    private let stripSpace = "videoTimelineStrip"

    var body: some View {
        let pixels = model.pixelsPerSecond
        let width = CGFloat(max(model.duration.seconds + 10, 30)) * CGFloat(pixels)
        VStack(spacing: 0) {
            header
            VideoDivider()
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        ShnappColor.surfaceMuted
                            .frame(height: rulerHeight)
                            .overlay(alignment: .bottom) { VideoDivider() }
                        ForEach(model.rows, id: \.self) { row in
                            rowLabel(row)
                                .frame(width: labelWidth, height: rowHeight)
                        }
                    }
                    .frame(width: labelWidth)
                    ScrollView(.horizontal) {
                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 0) {
                                ruler(width: width, pixels: pixels)
                                    .frame(width: width, height: rulerHeight)
                                ForEach(model.rows, id: \.self) { row in
                                    lane(row, width: width, pixels: pixels)
                                        .frame(width: width, height: rowHeight)
                                }
                            }
                            playhead(pixels: pixels)
                        }
                        .coordinateSpace(name: stripSpace)
                        .frame(width: width, height: rulerHeight + CGFloat(model.rows.count) * rowHeight, alignment: .topLeading)
                        .dropDestination(for: String.self) { items, location in
                            guard let token = items.first(where: { $0.hasPrefix("shnapp-") }) else { return false }
                            model.seek(to: VideoTime(seconds: Double(location.x) / pixels))
                            model.addDropped(token: token)
                            return true
                        }
                    }
                }
            }
        }
        .background(ShnappColor.surface)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Timeline")
                .font(ShnappFont.labelSmall)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
            Text(model.selection == nil ? "Select a clip to edit" : "Drag the middle to move, or an edge to trim")
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
    }

    // MARK: Ruler and playhead

    private func rulerStep(_ pixels: Double) -> Double {
        let steps: [Double] = [0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
        return steps.first { $0 * pixels >= 70 } ?? 600
    }

    private func ruler(width: CGFloat, pixels: Double) -> some View {
        let step = rulerStep(pixels)
        return Canvas { context, size in
            var time = 0.0
            while time * pixels <= Double(width) {
                let x = CGFloat(time * pixels)
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: size.height - 6))
                tick.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(tick, with: .color(ShnappColor.onSurfaceMuted), lineWidth: 1)
                let label = Text(timeLabel(time, step: step))
                    .font(ShnappFont.mono)
                    .foregroundStyle(ShnappColor.onSurfaceMuted)
                context.draw(label, at: CGPoint(x: x + 4, y: 3), anchor: .topLeading)
                time += step
            }
        }
        .background(ShnappColor.surfaceMuted)
        .overlay(alignment: .bottom) { VideoDivider() }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            model.seek(to: model.snapped(VideoTime(seconds: Double(value.location.x) / pixels)))
        })
    }

    private func playhead(pixels: Double) -> some View {
        let x = CGFloat(model.playhead.seconds * pixels)
        let height = rulerHeight + CGFloat(model.rows.count) * rowHeight
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(ShnappColor.primary)
                .frame(width: 1.5, height: height)
                .offset(x: x - 0.75)
                .allowsHitTesting(false)
            PlayheadCap()
                .fill(ShnappColor.primary)
                .frame(width: 10, height: 7)
                .offset(x: x - 5)
                .allowsHitTesting(false)
            Color.clear
                .frame(width: 10, height: rulerHeight)
                .contentShape(Rectangle())
                .offset(x: x - 5)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(stripSpace)).onChanged { value in
                    model.seek(to: model.snapped(VideoTime(seconds: Double(value.location.x) / pixels)))
                })
        }
    }

    private func timeLabel(_ seconds: Double, step: Double) -> String {
        let total = Int(seconds.rounded(.down))
        let minutes = total / 60
        let remainder = seconds - Double(minutes * 60)
        if step < 1 {
            return String(format: "%02d:%04.1f", minutes, remainder)
        }
        return String(format: "%02d:%02d", minutes, total - minutes * 60)
    }

    private func grid(width: CGFloat, pixels: Double) -> some View {
        let step = rulerStep(pixels)
        return Canvas { context, size in
            var time = 0.0
            while time * pixels <= Double(width) {
                let x = CGFloat(time * pixels)
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(line, with: .color(ShnappColor.divider), lineWidth: 1)
                time += step
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Row labels

    private func rowLabel(_ row: UUID) -> some View {
        let isAudio = VideoTracks.isAudio(model.project, row)
        let locked = model.project.lockedTrackIds.contains(row)
        let hidden = model.project.hiddenLayerIds.contains(row)
        let muted = isAudio && model.project.audioSegments.filter { $0.assetId == row }.allSatisfy(\.muted)
        return HStack(spacing: 6) {
            Image(systemName: laneSymbol(row))
                .font(.system(size: 11))
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
                .frame(width: 14)
            Text(rowName(row))
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.onSurface)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 2)
            GlassEffectContainer(spacing: 4) {
                HStack(spacing: 0) {
                    if isAudio {
                        laneButton(muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                   muted ? "Unmute track" : "Mute track", isActive: muted) { model.toggleMute(row) }
                    } else {
                        laneButton(hidden ? "eye.slash.fill" : "eye.fill",
                                   hidden ? "Show track" : "Hide track", isActive: hidden) { model.toggleVisible(row) }
                    }
                    laneButton(locked ? "lock.fill" : "lock.open.fill",
                               locked ? "Unlock track" : "Lock track", isActive: locked) { model.toggleLock(row) }
                }
            }
        }
        .padding(.horizontal, 8)
        .background(ShnappColor.surface)
        .overlay(alignment: .bottom) { VideoDivider() }
        .draggable(row.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let text = items.first, let source = UUID(uuidString: text), source != row else { return false }
            model.moveRow(source, to: row, after: false)
            return true
        }
    }

    /// A 20 pt glass lane control. The hit area is 28 pt so the small glass circle stays easy to press.
    private func laneButton(_ symbol: String, _ help: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(isActive ? ShnappColor.onPrimary : ShnappColor.onSurfaceSecondary)
                .frame(width: 20, height: 20)
                .chromeGlass(Circle(), tint: isActive ? ShnappColor.primary : nil, interactive: true)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func rowName(_ row: UUID) -> String {
        if row == .coreEmpty { return "Recording" }
        if VideoTracks.isAudio(model.project, row) { return model.assetName(row) }
        let rows = VideoTracks.visualRows(model.project).filter { $0 != .coreEmpty }
        let index = rows.firstIndex(of: row).map { rows.count - $0 } ?? 0
        let kind = model.clips(in: row).first?.kind ?? .overlay
        switch kind {
        case .image: return "Image \(index)"
        case .text: return "Text \(index)"
        default: return "Video \(index)"
        }
    }

    /// Lane icon by track type, matching the Windows lane headers.
    private func laneSymbol(_ row: UUID) -> String {
        if VideoTracks.isAudio(model.project, row) { return "waveform" }
        if row == .coreEmpty { return "play" }
        switch model.clips(in: row).first?.kind ?? .overlay {
        case .base: return "play"
        case .overlay: return "play.rectangle"
        case .image: return "photo"
        case .text: return "textformat"
        case .audio: return "waveform"
        }
    }

    // MARK: Lanes

    private func lane(_ row: UUID, width: CGFloat, pixels: Double) -> some View {
        let locked = model.project.lockedTrackIds.contains(row)
        let hidden = model.project.hiddenLayerIds.contains(row)
        let isAudio = VideoTracks.isAudio(model.project, row)
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(isAudio ? ShnappColor.accentVioletSoft : ShnappColor.primarySubtle)
                .overlay(grid(width: width, pixels: pixels))
                .overlay(alignment: .bottom) { VideoDivider() }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { value in
                    model.seek(to: VideoTime(seconds: Double(value.location.x) / pixels))
                    model.selection = nil
                })
            ForEach(model.clips(in: row)) { clip in
                clipView(clip, row: row, locked: locked, pixels: pixels)
            }
            ForEach(model.cuts(in: row)) { cut in
                cutMarker(cut, pixels: pixels)
            }
        }
        .opacity(hidden ? 0.45 : 1)
    }

    private func clipView(_ clip: VideoTimelineClip, row: UUID, locked: Bool, pixels: Double) -> some View {
        let preview = model.dragPreview?.clipID == clip.id ? model.dragPreview : nil
        let start = preview?.start ?? clip.start
        let end = preview?.end ?? clip.end
        let selected = model.selection == clip.selection
        let x = CGFloat(start.seconds * pixels)
        let w = max(6, CGFloat((end - start).seconds * pixels))
        let style = clipStyle(clip.kind)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6)
                .fill(style.fill)
            HStack(spacing: 5) {
                if w >= 44 {
                    Image(systemName: style.symbol)
                        .font(.system(size: 9, weight: .semibold))
                }
                Text(clip.label)
                    .font(ShnappFont.labelSmall)
                    .lineLimit(1)
            }
            .foregroundStyle(ShnappColor.onPrimary)
            .padding(.leading, 7)
            .padding(.trailing, 10)
            if !locked {
                edgeHandle(clip, leading: true, pixels: pixels)
                    .frame(maxWidth: .infinity, alignment: .leading)
                edgeHandle(clip, leading: false, pixels: pixels)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(width: w, height: rowHeight - 8)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? ShnappColor.onPrimary : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .offset(x: x, y: 4)
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !locked else { return }
                if abs(value.translation.width) < 2 { return }
                let delta = VideoTime(seconds: Double(value.translation.width) / pixels)
                let moved = movedStart(clip, delta: delta)
                model.dragPreview = VideoDragPreview(clipID: clip.id, start: moved, end: moved + (clip.end - clip.start))
            }
            .onEnded { value in
                if abs(value.translation.width) < 2 {
                    model.selection = clip.selection
                    return
                }
                let target = model.dragPreview?.start ?? clip.start
                model.dragPreview = nil
                if !locked { model.moveClip(clip, to: target) }
                model.selection = clip.selection
            })
    }

    /// Start time for a dragged clip, snapped to the nearest edge (start or end) within range.
    private func movedStart(_ clip: VideoTimelineClip, delta: VideoTime) -> VideoTime {
        let proposedStart: VideoTime = clip.start + delta
        let proposedEnd: VideoTime = clip.end + delta
        let startShift: VideoTime = model.snapped(proposedStart, excluding: clip.id) - proposedStart
        let endShift: VideoTime = model.snapped(proposedEnd, excluding: clip.id) - proposedEnd
        let shift = abs(endShift.ticks) < abs(startShift.ticks) ? endShift : startShift
        return proposedStart + shift
    }

    private func edgeHandle(_ clip: VideoTimelineClip, leading: Bool, pixels: Double) -> some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 8)
            .overlay {
                RoundedRectangle(cornerRadius: 2)
                    .fill(ShnappColor.onPrimary.opacity(0.9))
                    .frame(width: 4, height: 14)
            }
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { value in
                    let delta = VideoTime(seconds: Double(value.translation.width) / pixels)
                    let time = leading ? clip.start + delta : clip.end + delta
                    let limited = model.snapped(time, excluding: clip.id)
                    let start = leading ? limited : clip.start
                    let end = leading ? clip.end : limited
                    model.dragPreview = VideoDragPreview(clipID: clip.id, start: start, end: end)
                }
                .onEnded { value in
                    let delta = VideoTime(seconds: Double(value.translation.width) / pixels)
                    let time = leading ? clip.start + delta : clip.end + delta
                    model.dragPreview = nil
                    model.trimClip(clip, leading: leading, to: model.snapped(time, excluding: clip.id))
                })
    }

    // MARK: Transitions

    /// A 16 pt marker on the cut, as on Windows: primary when a transition exists, a quiet plus when it does not.
    /// The shaded span shows the transition's duration.
    private func cutMarker(_ cut: VideoTimelineCut, pixels: Double) -> some View {
        let x = CGFloat(cut.time.seconds * pixels)
        return ZStack(alignment: .topLeading) {
            if let transition = cut.transition {
                let span = max(16, CGFloat(transition.duration.seconds * pixels))
                let selected = model.selection == .transition(transition.id)
                RoundedRectangle(cornerRadius: 3)
                    .fill(ShnappColor.primary.opacity(selected ? 0.28 : 0.17))
                    .frame(width: span, height: rowHeight - 8)
                    .offset(x: x - span / 2, y: 4)
                    .allowsHitTesting(false)
                Button {
                    model.selection = .transition(transition.id)
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(ShnappColor.primary)
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(selected ? ShnappColor.onSurface : ShnappColor.onSurfaceSecondary, lineWidth: selected ? 2 : 1)
                        Image(systemName: transition.effect.videoSymbol)
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(ShnappColor.onPrimary)
                    }
                    .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
                .help("\(transition.effect.videoName) transition · select to change")
                .offset(x: x - 12, y: (rowHeight - 24) / 2)
            } else {
                Button {
                    model.addTransition(at: cut)
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(ShnappColor.surfaceElevated)
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(ShnappColor.onSurfaceSecondary, lineWidth: 1)
                        Image(systemName: "plus")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(ShnappColor.onSurfaceSecondary)
                    }
                    .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
                .help("Add a transition at this cut")
                .offset(x: x - 12, y: (rowHeight - 24) / 2)
            }
        }
    }

    // MARK: Clip colours

    private struct ClipStyle {
        let fill: Color
        let symbol: String
    }

    /// Clip fills follow the track type: the base recording in primary, visual overlays (video, image, text) in violet,
    /// and audio in the Windows green.
    private func clipStyle(_ kind: VideoClipKind) -> ClipStyle {
        let audio = ShnappColor.adaptive(light: 0xFF23735F, dark: 0xFF2E7D66)
        switch kind {
        case .base:
            return ClipStyle(fill: ShnappColor.primary, symbol: "play.fill")
        case .overlay:
            return ClipStyle(fill: ShnappColor.accentViolet, symbol: "play.rectangle.fill")
        case .image:
            return ClipStyle(fill: ShnappColor.accentViolet, symbol: "photo")
        case .text:
            return ClipStyle(fill: ShnappColor.accentViolet, symbol: "textformat")
        case .audio:
            return ClipStyle(fill: audio, symbol: "waveform")
        }
    }


    // MARK: Playhead cap

    private struct PlayheadCap: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.closeSubpath()
            return path
        }
    }
}
