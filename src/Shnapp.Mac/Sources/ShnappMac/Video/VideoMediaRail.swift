import AppKit
import CoreGraphics
import SwiftUI

/// Saved captures and videos from the library. Click opens an item, + adds it at the playhead, and dragging drops it on the timeline.
struct VideoMediaRail: View {
    let model: VideoEditorModel

    var body: some View {
        let images = LibraryStore.shared.summaries
        let videos = VideoLibrary.shared.summaries
        VStack(spacing: 0) {
            HStack {
                Text("Media")
                    .font(ShnappFont.headlineSmall)
                    .foregroundStyle(ShnappColor.onSurface)
                Spacer(minLength: 8)
                VideoToolButton("xmark", "Close media · Esc", size: 28, iconSize: 11) {
                    model.railVisible = false
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            VideoDivider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    sectionTitle("Images")
                    ForEach(images) { item in
                        VideoMediaCard(
                            title: item.title,
                            subtitle: "\(item.viewport.width.formatted(.number.precision(.fractionLength(0)))) × \(item.viewport.height.formatted(.number.precision(.fractionLength(0))))",
                            thumbnail: VideoRailThumbnails.shared.images[item.id],
                            symbol: "photo",
                            token: VideoRailToken.make(.image, id: item.id),
                            open: { await EditorWindowController.shared.open(id: item.id) },
                            model: model)
                            .task(id: item.id) {
                                VideoRailThumbnails.shared.loadImage(id: item.id, root: LibraryStore.shared.root)
                            }
                    }
                    sectionTitle("Videos")
                    ForEach(videos) { item in
                        VideoMediaCard(
                            title: item.title,
                            subtitle: item.duration.displayText,
                            thumbnail: VideoLibrary.shared.thumbnails[item.id],
                            symbol: "play.fill",
                            token: VideoRailToken.make(.video, id: item.id),
                            open: { await VideoEditorWindowController.shared.open(id: item.id) },
                            model: model)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }
        }
        .background(ShnappColor.surface)
        .task {
            await LibraryStore.shared.reload()
            await VideoLibrary.shared.reload()
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(ShnappFont.labelSmall)
            .foregroundStyle(ShnappColor.onSurfaceSecondary)
            .padding(.top, 4)
            .padding(.leading, 2)
    }
}

/// A library-style card: 12 pt radius, 1 pt border, quiet thumbnail well, label-style title.
private struct VideoMediaCard: View {
    let title: String
    let subtitle: String
    let thumbnail: CGImage?
    let symbol: String
    let token: String
    let open: @MainActor () async -> Void
    let model: VideoEditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                ShnappColor.surfaceMuted
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 18))
                        .foregroundStyle(ShnappColor.onSurfaceMuted)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: ShnappRadius.md))
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(ShnappFont.label)
                        .foregroundStyle(ShnappColor.onSurface)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(ShnappFont.bodySmall)
                        .foregroundStyle(ShnappColor.onSurfaceSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                VideoToolButton("plus", "Add at playhead", size: 28, iconSize: 12) {
                    model.addLibraryItem(token: token)
                }
            }
        }
        .padding(8)
        .background(ShnappColor.surface, in: RoundedRectangle(cornerRadius: ShnappRadius.lg))
        .overlay(RoundedRectangle(cornerRadius: ShnappRadius.lg).strokeBorder(ShnappColor.border, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: ShnappRadius.lg))
        .onTapGesture {
            Task { await open() }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(title)
        .draggable(token)
    }
}


/// Thumbnails for saved captures in the rail. Decoded off the main actor, one load per capture.
@MainActor
@Observable
final class VideoRailThumbnails {
    static let shared = VideoRailThumbnails()

    private(set) var images: [UUID: CGImage] = [:]
    @ObservationIgnored private var requested: Set<UUID> = []

    func loadImage(id: UUID, root: URL) {
        guard requested.insert(id).inserted else { return }
        Task {
            let image = await Task.detached { () -> CGImage? in
                guard let directory = try? CoreBridge.documentDirectory(root: root, id: id) else { return nil }
                let candidates = ["preview.png", "original.png"].map { directory.appending(path: $0) }
                guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
                      let full = ImageFiles.readImage(at: url) else { return nil }
                return ImageFiles.thumbnail(full, maxSide: 160)
            }.value
            images[id] = image
        }
    }
}

/// Drag and drop carries the kind and library id, so files are resolved only when they are used.
enum VideoRailToken {
    enum Kind: String {
        case image
        case video
    }

    static func make(_ kind: Kind, id: UUID) -> String {
        "shnapp-\(kind.rawValue):\(id.uuidString)"
    }

    static func parse(_ token: String) -> (Kind, UUID)? {
        guard token.hasPrefix("shnapp-"), let separator = token.firstIndex(of: ":") else { return nil }
        let kindName = String(token[token.index(token.startIndex, offsetBy: 7)..<separator])
        guard let kind = Kind(rawValue: kindName),
              let id = UUID(uuidString: String(token[token.index(after: separator)...])) else { return nil }
        return (kind, id)
    }
}

extension VideoEditorModel {
    /// Adds a library capture or video at the playhead. Paths are resolved off the main actor.
    func addLibraryItem(token: String) {
        guard let (kind, id) = VideoRailToken.parse(token) else { return }
        let imageRoot = LibraryStore.shared.root
        let videoRoot = VideoLibrary.shared.root
        let recording = VideoLibrary.shared.summaries.first { $0.id == id }?.recordingRelativePath
        Task {
            let url: URL? = await Task.detached { () -> URL? in
                switch kind {
                case .image:
                    guard let directory = try? CoreBridge.documentDirectory(root: imageRoot, id: id) else { return nil }
                    let candidates = ["preview.png", "original.png"].map { directory.appending(path: $0) }
                    return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
                case .video:
                    guard let recording, let directory = try? CoreBridge.videoProjectDirectory(root: videoRoot, id: id) else { return nil }
                    return directory.appending(path: recording)
                }
            }.value
            guard let url else {
                notify("That item is no longer in the library.", .failure)
                return
            }
            switch kind {
            case .image: addImage(from: url)
            case .video: addVideo(from: url)
            }
        }
    }

    /// Drop handler for the timeline: the playhead already sits at the drop point.
    func addDropped(token: String) {
        addLibraryItem(token: token)
    }
}

private extension VideoTime {
    var displayText: String {
        let total = max(0, seconds)
        let minutes = Int(total) / 60
        return String(format: "%d:%04.1f", minutes, total - Double(minutes * 60))
    }
}
