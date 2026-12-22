import AVFoundation
import CoreGraphics
import Foundation
import Observation

/// Video projects for the library. Core lists them newest first and skips unreadable ones.
@MainActor
@Observable
final class VideoLibrary {
    static let shared = VideoLibrary(root: LibraryLocation.defaultRoot)

    let root: URL
    private(set) var summaries: [VideoProjectSummary] = []
    private(set) var thumbnails: [UUID: CGImage] = [:]
    var errorMessage: String?

    init(root: URL) {
        self.root = root
    }

    func reload() async {
        let root = root
        do {
            let loaded = try await Task.detached { try CoreBridge.listVideoProjects(root: root) }.value
            summaries = loaded
            errorMessage = nil
            await loadMissingThumbnails(for: loaded)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Opens and validates one project off the main actor.
    func project(id: UUID) async throws -> VideoProject {
        let root = root
        return try await Task.detached { try CoreBridge.openVideoProject(root: root, id: id) }.value
    }

    private func loadMissingThumbnails(for loaded: [VideoProjectSummary]) async {
        let root = root
        for summary in loaded where thumbnails[summary.id] == nil {
            let image = await VideoLibrary.thumbnail(root: root, summary: summary)
            if let image {
                thumbnails[summary.id] = image
            }
        }
    }

    /// The first frame of the project's recording, scaled for a library tile.
    nonisolated static func thumbnail(root: URL, summary: VideoProjectSummary) async -> CGImage? {
        guard let directory = try? CoreBridge.videoProjectDirectory(root: root, id: summary.id) else { return nil }
        let url = directory.appending(path: summary.recordingRelativePath)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        return try? await generator.image(at: .zero).image
    }
}
