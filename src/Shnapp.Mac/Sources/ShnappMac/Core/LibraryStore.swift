import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Observation

enum LibraryLocation {
    /// Mirrors the Windows app's LocalApplicationData\Shnapp root. SHNAPP_LIBRARY_ROOT overrides it for testing.
    static var defaultRoot: URL {
        if let override = ProcessInfo.processInfo.environment["SHNAPP_LIBRARY_ROOT"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appending(path: "Shnapp", directoryHint: .isDirectory)
    }
}

extension Notification.Name {
    /// Posted after a rename is saved. userInfo holds "id" (UUID) and "title" (String) so an open editor can follow.
    static let shnappRenamed = Notification.Name("ShnappRenamed")
}

enum LibraryError: LocalizedError {
    case missingDocument
    case missingImage
    case exportFailed

    var errorDescription: String? {
        switch self {
        case .missingDocument: "This shnapp is no longer in your Library."
        case .missingImage: "This shnapp's original image is missing."
        case .exportFailed: "This shnapp could not be exported."
        }
    }
}

@MainActor
@Observable
final class LibraryStore {
    static let shared = LibraryStore(root: LibraryLocation.defaultRoot)

    let root: URL
    let browser = LibraryBrowserModel()
    private(set) var summaries: [ShnappSummary] = []
    private(set) var hasLoaded = false
    private(set) var fileSizes: [UUID: Int64] = [:]
    private(set) var activeThumbnailLoads = 0
    var errorMessage: String?
    var query = ""

    /// Decoded thumbnails kept in memory. Least recently used cards not on screen are dropped first.
    static let thumbnailCacheLimit = 300

    private struct ThumbnailLoad {
        let stamp: Date
        let token: UInt64
    }

    @ObservationIgnored private var thumbnails: [UUID: LibraryThumbnail] = [:]
    @ObservationIgnored private var sizeStamps: [UUID: Date] = [:]
    @ObservationIgnored private var loadingThumbnails: [UUID: ThumbnailLoad] = [:]
    @ObservationIgnored private var clock: UInt64 = 0
    @ObservationIgnored private var latestReload: UInt64 = 0
    @ObservationIgnored private let thumbnailLimiter = ThumbnailLimiter(limit: 4)

    init(root: URL) {
        self.root = root
    }

    /// The number of thumbnails whose images are currently decoded in memory.
    var decodedThumbnailCount: Int {
        thumbnails.values.filter { $0.image != nil }.count
    }

    func reload() async {
        let root = root
        let sequence = nextTick()
        latestReload = sequence
        do {
            let loaded = try await Task.detached { try CoreBridge.listSummaries(root: root) }.value
            guard sequence == latestReload else { return }
            summaries = loaded
            errorMessage = nil
            hasLoaded = true
            forgetMissing(keeping: Set(loaded.map(\.id)))
            await refreshFileSizes()
        } catch {
            guard sequence == latestReload else { return }
            hasLoaded = true
            errorMessage = error.localizedDescription
        }
    }

    func create(image: CGImage, captureKind: String) async throws -> ShnappDocument {
        var document = ShnappDocument(
            id: UUID(),
            title: "Shnapp \(Date.now.formatted(date: .abbreviated, time: .shortened))",
            createdAt: Date(),
            captureKind: captureKind,
            pixelWidth: image.width,
            pixelHeight: image.height)
        document.hasWindowShadow = captureKind == "Window" && SettingsStore.current.windowShadow
        let root = root
        try await Task.detached {
            let directory = try CoreBridge.documentDirectory(root: root, id: document.id)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try ImageFiles.writePNG(image, to: directory.appending(path: "original.png"))
            try CoreBridge.saveDocument(root: root, document: document)
        }.value
        await reload()
        return document
    }

    func delete(_ id: UUID) async {
        await delete([id])
    }

    func delete(_ ids: [UUID]) async {
        guard !ids.isEmpty else { return }
        for id in ids {
            await closeOpenEditor(id)
        }
        let root = root
        let failure = await Task.detached { () -> String? in
            for id in ids {
                do {
                    try CoreBridge.deleteDocument(root: root, id: id)
                } catch {
                    return error.localizedDescription
                }
            }
            return nil
        }.value
        await reload()
        if let failure {
            errorMessage = failure
        }
    }

    /// Writes an open editor's pending edits, then closes its window. Otherwise its autosave would bring a deleted shnapp back.
    private func closeOpenEditor(_ id: UUID) async {
        guard EditorWindowController.shared.isOpen(id) else { return }
        await EditorWindowController.shared.flushPendingSave(id)
        EditorWindowController.shared.close(id)
    }

    /// Saves a new title after the Core's rules: trimmed, 1–120 characters, no control characters.
    func rename(_ id: UUID, to title: String) async throws {
        let normalized = try LibraryTitle.normalize(title)
        await EditorWindowController.shared.flushPendingSave(id)
        let root = root
        try await Task.detached {
            guard var document = try CoreBridge.openDocument(root: root, id: id) else {
                throw LibraryError.missingDocument
            }
            document.title = normalized
            try CoreBridge.saveDocument(root: root, document: document)
        }.value
        NotificationCenter.default.post(name: .shnappRenamed, object: nil, userInfo: ["id": id, "title": normalized])
        await reload()
    }

    /// Copies a shnapp's document and images under a new ID, as the Windows app's Clone does.
    @discardableResult
    func clone(_ id: UUID) async -> UUID? {
        guard let source = summaries.first(where: { $0.id == id }) else {
            errorMessage = LibraryError.missingDocument.localizedDescription
            return nil
        }
        let title = LibraryTitle.copyTitle(of: source.title, existing: summaries.map(\.title))
        let copyID = UUID()
        let root = root
        var failure: String?
        do {
            try await Task.detached { () throws -> Void in
                guard var document = try CoreBridge.openDocument(root: root, id: id) else {
                    throw LibraryError.missingDocument
                }
                let sourceDirectory = try CoreBridge.documentDirectory(root: root, id: id)
                guard FileManager.default.fileExists(atPath: sourceDirectory.appending(path: "original.png").path) else {
                    throw LibraryError.missingImage
                }
                let destination = try CoreBridge.documentDirectory(root: root, id: copyID)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                do {
                    for name in ["original.png", "preview.png", "shnapp.png"] {
                        let from = sourceDirectory.appending(path: name)
                        if FileManager.default.fileExists(atPath: from.path) {
                            try FileManager.default.copyItem(at: from, to: destination.appending(path: name))
                        }
                    }
                    document.id = copyID
                    document.title = title
                    document.createdAt = Date()
                    try CoreBridge.saveDocument(root: root, document: document)
                } catch {
                    try? FileManager.default.removeItem(at: destination)
                    throw error
                }
            }.value
        } catch {
            failure = error.localizedDescription
        }
        await reload()
        if let failure {
            errorMessage = failure
            return nil
        }
        return copyID
    }

    /// Writes the document and its flattened preview, then refreshes the library entry.
    func persist(_ document: ShnappDocument, preview: CGImage?) async throws {
        let root = root
        try await Task.detached {
            if let preview {
                let directory = try CoreBridge.documentDirectory(root: root, id: document.id)
                try ImageFiles.writePNG(preview, to: directory.appending(path: "preview.png"))
            }
            try CoreBridge.saveDocument(root: root, document: document)
        }.value
        await reload()
        if let summary = summaries.first(where: { $0.id == document.id }) {
            await loadThumbnail(for: summary, force: true)
        }
    }

    /// The observable thumbnail for one card. Creating it does not notify observers.
    func thumbnail(for id: UUID) -> LibraryThumbnail {
        let entry: LibraryThumbnail
        if let existing = thumbnails[id] {
            entry = existing
        } else {
            entry = LibraryThumbnail()
            thumbnails[id] = entry
        }
        entry.lastUsed = nextTick()
        return entry
    }

    /// Decodes a card's thumbnail off the main actor. Repeated requests for a saved version share one load.
    /// A newer request for the same card supersedes an older one, and only the latest writes the card.
    func loadThumbnail(for summary: ShnappSummary, force: Bool = false) async {
        let id = summary.id
        let entry = thumbnail(for: id)
        if !force, entry.stamp == summary.modifiedAt { return }
        guard loadingThumbnails[id]?.stamp != summary.modifiedAt else { return }

        let token = nextTick()
        loadingThumbnails[id] = ThumbnailLoad(stamp: summary.modifiedAt, token: token)
        activeThumbnailLoads += 1
        await thumbnailLimiter.acquire()
        let root = root
        let image = await Task.detached { LibraryStore.decodeThumbnail(root: root, id: id) }.value
        await thumbnailLimiter.release()
        activeThumbnailLoads -= 1
        guard loadingThumbnails[id]?.token == token else { return }
        loadingThumbnails[id] = nil
        thumbnail(for: id).finish(image, stamp: summary.modifiedAt)
        trimThumbnailCache()
    }

    /// Renders a shnapp exactly as the editor's export does, from the saved document on disk.
    /// An open editor's pending edits are written first, so the result matches what is on screen.
    func flattenedImage(id: UUID) async throws -> CGImage {
        await EditorWindowController.shared.flushPendingSave(id)
        let root = root
        let inputs = try await Task.detached { () throws -> (ShnappDocument, CGImage, RedactionAssets) in
            guard let document = try CoreBridge.openDocument(root: root, id: id) else {
                throw LibraryError.missingDocument
            }
            let directory = try CoreBridge.documentDirectory(root: root, id: id)
            guard let base = ImageFiles.readImage(at: directory.appending(path: "original.png")) else {
                throw LibraryError.missingImage
            }
            return (document, base, RedactionAssets.make(from: base))
        }.value
        guard let image = EditorExport.flatten(document: inputs.0, base: inputs.1, assets: inputs.2) else {
            throw LibraryError.exportFailed
        }
        return image
    }

    /// Writes the flattened image to the document's shnapp.png, the file the Windows app exports, and returns its URL.
    func savePNG(for id: UUID) async throws -> URL {
        let image = try await flattenedImage(id: id)
        let root = root
        return try await Task.detached { () throws -> URL in
            guard let data = ImageFiles.pngData(image) else { throw LibraryError.exportFailed }
            let url = try CoreBridge.documentDirectory(root: root, id: id).appending(path: "shnapp.png")
            try data.write(to: url, options: .atomic)
            return url
        }.value
    }

    /// Writes a snapshot to a temporary folder so later edits cannot change a file that is being shared.
    func shareFile(for summary: ShnappSummary) async throws -> URL {
        let image = try await flattenedImage(id: summary.id)
        let title = summary.title
        return try await Task.detached { () throws -> URL in
            guard let data = ImageFiles.pngData(image) else { throw LibraryError.exportFailed }
            let folder = FileManager.default.temporaryDirectory
                .appending(path: "Shnapp-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: "\(LibraryTitle.fileStem(for: title)).png")
            try data.write(to: url, options: .atomic)
            return url
        }.value
    }

    private func refreshFileSizes() async {
        let root = root
        let stale = summaries
            .filter { sizeStamps[$0.id] != $0.modifiedAt }
            .map { ($0.id, $0.modifiedAt) }
        guard !stale.isEmpty else { return }
        let sizes = await Task.detached { () -> [UUID: Int64] in
            var result: [UUID: Int64] = [:]
            for (id, _) in stale {
                guard let directory = try? CoreBridge.documentDirectory(root: root, id: id) else { continue }
                result[id] = LibraryStore.directorySize(directory)
            }
            return result
        }.value
        let current = Dictionary(summaries.map { ($0.id, $0.modifiedAt) }, uniquingKeysWith: { _, new in new })
        for (id, modifiedAt) in stale where current[id] == modifiedAt {
            guard let size = sizes[id] else { continue }
            sizeStamps[id] = modifiedAt
            fileSizes[id] = size
        }
    }

    private func forgetMissing(keeping ids: Set<UUID>) {
        thumbnails = thumbnails.filter { ids.contains($0.key) }
        sizeStamps = sizeStamps.filter { ids.contains($0.key) }
        fileSizes = fileSizes.filter { ids.contains($0.key) }
    }

    /// Drops the least recently used decoded images beyond the limit. Cards on screen keep theirs.
    private func trimThumbnailCache() {
        let decoded = thumbnails.values.filter { $0.image != nil }
        let excess = decoded.count - Self.thumbnailCacheLimit
        guard excess > 0 else { return }
        let idle = decoded.filter { !$0.isShown }.sorted { $0.lastUsed < $1.lastUsed }
        for entry in idle.prefix(excess) {
            entry.evict()
        }
    }

    private func nextTick() -> UInt64 {
        clock += 1
        return clock
    }

    nonisolated static func decodeThumbnail(root: URL, id: UUID) -> CGImage? {
        guard let directory = try? CoreBridge.documentDirectory(root: root, id: id) else { return nil }
        let candidates = ["preview.png", "original.png"].map { directory.appending(path: $0) }
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    nonisolated static func directorySize(_ directory: URL) -> Int64 {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) else { return 0 }
        return entries.reduce(Int64(0)) { total, url in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if values?.isDirectory == true {
                return total + directorySize(url)
            }
            return total + Int64(values?.fileSize ?? 0)
        }
    }
}
