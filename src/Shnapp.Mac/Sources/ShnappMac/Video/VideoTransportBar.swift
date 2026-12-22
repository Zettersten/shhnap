import SwiftUI

/// Transport row over the stage, in one glass capsule: play or pause, the playhead timecode, a scrubber, and the total length.
struct VideoTransportBar: View {
    let model: VideoEditorModel

    var body: some View {
        HStack(spacing: 10) {
            VideoToolButton(model.isPlaying ? "pause.fill" : "play.fill", "Play or pause · Space; J / K / L shuttle",
                            size: 28, iconSize: 13, corner: 14) {
                model.togglePlayback()
            }
            Text(VideoFormat.clock(model.playhead))
                .font(ShnappFont.mono)
                .foregroundStyle(ShnappColor.onSurface)
                .frame(minWidth: 40, alignment: .leading)
            VideoScrubber(model: model)
            Text(VideoFormat.clock(model.duration))
                .font(ShnappFont.mono)
                .foregroundStyle(ShnappColor.onSurface)
                .frame(minWidth: 40, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .chromeGlass(Capsule())
    }
}

/// A 4 pt track with a primary fill up to the playhead and a 12 pt thumb. The thumb has a specular highlight.
/// The hit area is 20 pt tall; dragging anywhere on it seeks, and hovering shows the time under the pointer.
@MainActor
final class ScrubberHover: ObservableObject {
    @Published var x: CGFloat?
}

struct VideoScrubber: View {
    let model: VideoEditorModel

    @StateObject private var hover = ScrubberHover()
    private let trackHeight: CGFloat = 4
    private let thumbSize: CGFloat = 12
    private let hitHeight: CGFloat = 20

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let x = CGFloat(fraction) * width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(ShnappColor.divider)
                    .frame(height: trackHeight)
                Capsule()
                    .fill(ShnappColor.primary)
                    .frame(width: x, height: trackHeight)
                thumb
                    .offset(x: x - thumbSize / 2)
                if let hoverX = hover.x {
                    timeBubble(at: hoverX, width: width)
                }
            }
            .frame(width: width, height: geometry.size.height)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hover.x = min(max(location.x, 0), width)
                case .ended:
                    hover.x = nil
                }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let clamped = min(max(value.location.x, 0), width)
                model.seek(to: VideoTime(seconds: Double(clamped / width) * model.duration.seconds))
            })
        }
        .frame(height: hitHeight)
    }

    private var thumb: some View {
        Circle()
            .fill(ShnappColor.primary)
            .overlay {
                Circle()
                    .fill(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0)],
                                         startPoint: .top, endPoint: .center))
                    .padding(1.5)
            }
            .overlay(Circle().strokeBorder(ShnappColor.onPrimary, lineWidth: 1))
            .frame(width: thumbSize, height: thumbSize)
            .allowsHitTesting(false)
    }

    private func timeBubble(at x: CGFloat, width: CGFloat) -> some View {
        let seconds = Double(x / width) * model.duration.seconds
        let bubbleWidth: CGFloat = 64
        return Text(VideoFormat.timecode(VideoTime(seconds: seconds)))
            .font(ShnappFont.mono)
            .foregroundStyle(ShnappColor.onSurface)
            .frame(width: bubbleWidth)
            .padding(.vertical, 3)
            .background(ShnappColor.surfaceElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(ShnappColor.border, lineWidth: 1))
            .offset(x: min(max(x - bubbleWidth / 2, 0), width - bubbleWidth), y: -26)
            .allowsHitTesting(false)
    }

    private var fraction: Double {
        let length = model.duration.seconds
        guard length > 0 else { return 0 }
        return min(max(model.playhead.seconds / length, 0), 1)
    }
}
