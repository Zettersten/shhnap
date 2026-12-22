import AppKit
import CoreGraphics
import SwiftUI

/// The composed frame at the playhead, edge to edge in the stage. Outside the frame the checkerboard shows through.
/// Handles for the selected visual clip sit on top.
struct VideoPreviewView: View {
    let model: VideoEditorModel

    var body: some View {
        GeometryReader { geometry in
            let canvas = CGSize(width: model.project.width, height: model.project.height)
            let frame = fittedFrame(in: geometry.size, canvas: canvas)
            let scale = frame.width / max(canvas.width, 1)
            ZStack(alignment: .topLeading) {
                VideoCheckerboard()
                Color.black
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                if let image = model.previewImage {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }
                Rectangle()
                    .strokeBorder(ShnappColor.border, lineWidth: 1)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .allowsHitTesting(false)
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .gesture(SpatialTapGesture().onEnded { value in
                        model.selection = visualSelection(at: value.location, frame: frame, scale: scale)
                    })
                if let selection = model.selection, let bounds = currentBounds(for: selection) {
                    handles(for: selection, bounds: bounds, frame: frame, scale: scale)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
        }
        .background(ShnappColor.canvasBase)
    }

    private func handles(for selection: VideoSelection, bounds committed: VideoRect, frame: CGRect, scale: CGFloat) -> some View {
        let bounds = model.canvasDrag?.selection == selection ? (model.canvasDrag?.draft ?? committed) : committed
        let box = CGRect(x: frame.minX + CGFloat(bounds.x) * scale,
                         y: frame.minY + CGFloat(bounds.y) * scale,
                         width: CGFloat(bounds.width) * scale,
                         height: CGFloat(bounds.height) * scale)
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .strokeBorder(ShnappColor.selectionStroke, lineWidth: 1.5)
                .frame(width: box.width, height: box.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        updateDrag(value, selection: selection, committed: committed, scale: scale, resize: false)
                    }
                    .onEnded { _ in endDrag() })
                .offset(x: box.minX, y: box.minY)
            Circle()
                .fill(ShnappColor.captureHandle)
                .overlay(Circle().strokeBorder(ShnappColor.onPrimary, lineWidth: 1.5))
                .frame(width: 10, height: 10)
                .offset(x: box.maxX - 5, y: box.maxY - 5)
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        updateDrag(value, selection: selection, committed: committed, scale: scale, resize: true)
                    }
                    .onEnded { _ in endDrag() })
        }
    }

    private func updateDrag(_ value: DragGesture.Value, selection: VideoSelection, committed: VideoRect,
                            scale: CGFloat, resize: Bool) {
        if model.canvasDrag?.selection != selection {
            model.canvasDrag = VideoCanvasDrag(selection: selection, origin: committed, draft: committed)
        }
        guard let origin = model.canvasDrag?.origin else { return }
        let dx = Double(value.translation.width / max(scale, 0.0001))
        let dy = Double(value.translation.height / max(scale, 0.0001))
        var draft = origin
        if resize {
            draft.width = max(16, origin.width + dx)
            draft.height = max(16, origin.height + dy)
        } else {
            draft.x = origin.x + dx
            draft.y = origin.y + dy
        }
        model.canvasDrag?.draft = draft
    }

    private func endDrag() {
        guard let drag = model.canvasDrag else { return }
        model.canvasDrag = nil
        if drag.draft != drag.origin {
            model.setBounds(drag.draft, for: drag.selection)
        }
    }

    /// The visual item under a click at the playhead, topmost first.
    private func visualSelection(at point: CGPoint, frame: CGRect, scale: CGFloat) -> VideoSelection? {
        let x = Double((point.x - frame.minX) / max(scale, 0.0001))
        let y = Double((point.y - frame.minY) / max(scale, 0.0001))
        let time = model.playhead
        for row in VideoTracks.visualRows(model.project) where row != .coreEmpty && !model.project.hiddenLayerIds.contains(row) {
            let active: [(VideoSelection, VideoRect)] =
                model.project.textOverlays.filter { VideoTracks.layer($0) == row && $0.start <= time && time < $0.end }
                    .map { (.text($0.id), $0.bounds) }
                + model.project.imageOverlays.filter { VideoTracks.layer($0) == row && $0.start <= time && time < $0.end }
                    .map { (.image($0.id), $0.bounds) }
                + model.project.videoOverlays.filter { VideoTracks.layer($0) == row && $0.start <= time && time < $0.end }
                    .map { (.overlay($0.id), $0.bounds) }
            if let hit = active.first(where: { contains($0.1, x: x, y: y) }) {
                return hit.0
            }
        }
        return nil
    }

    private func contains(_ rect: VideoRect, x: Double, y: Double) -> Bool {
        x >= rect.x && x <= rect.x + rect.width && y >= rect.y && y <= rect.y + rect.height
    }

    private func currentBounds(for selection: VideoSelection) -> VideoRect? {
        switch selection {
        case .overlay(let id): model.project.videoOverlays.first { $0.id == id }?.bounds
        case .image(let id): model.project.imageOverlays.first { $0.id == id }?.bounds
        case .text(let id): model.project.textOverlays.first { $0.id == id }?.bounds
        default: nil
        }
    }

    private func fittedFrame(in size: CGSize, canvas: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0, canvas.width > 0, canvas.height > 0 else { return .zero }
        let fit = min(size.width / canvas.width, size.height / canvas.height)
        let scale = max(0.05, min(fit, 4))
        let width = canvas.width * scale
        let height = canvas.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }
}

/// Transparent-canvas backdrop: 18 pt checks in `canvasBase` and `canvasChecker`, as on Windows.
struct VideoCheckerboard: View {
    let tile: CGFloat = 18

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ShnappColor.canvasBase))
            var checks = Path()
            let columns = Int((size.width / tile).rounded(.up))
            let rows = Int((size.height / tile).rounded(.up))
            for row in 0..<rows {
                for column in stride(from: row % 2, to: columns, by: 2) {
                    checks.addRect(CGRect(x: CGFloat(column) * tile, y: CGFloat(row) * tile, width: tile, height: tile))
                }
            }
            context.fill(checks, with: .color(ShnappColor.canvasChecker))
        }
    }
}

