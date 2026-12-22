import SwiftUI

/// Bottom status line, a glass capsule: the selected item's name, the project's size, length and format, and the playhead and range on the right.
struct VideoStatusBar: View {
    let model: VideoEditorModel

    var body: some View {
        HStack(spacing: 10) {
            Text(name)
                .font(ShnappFont.bodySmall.weight(.semibold))
                .foregroundStyle(ShnappColor.onSurface)
                .lineLimit(1)
            Text(verbatim: "\(model.project.width) × \(model.project.height) · \(VideoFormat.clock(model.duration)) · MP4")
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let start = model.markIn, let end = model.markOut {
                Text("Range \(VideoFormat.timecode(start))–\(VideoFormat.timecode(end))")
                    .font(ShnappFont.mono)
                    .foregroundStyle(ShnappColor.onSurfaceSecondary)
                    .lineLimit(1)
            }
            Text(verbatim: "Frame \(VideoFormat.frameNumber(model.playhead, frameRate: model.project.frameRate)) · \(model.project.frameRate) fps")
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: 28)
        .frame(maxWidth: .infinity)
        .chromeGlass(Capsule())
    }

    private var name: String {
        if let selection = model.selection, let clip = model.clip(for: selection) {
            return clip.label
        }
        return model.project.title
    }
}
