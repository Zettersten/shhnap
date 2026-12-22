import CShnappCore
import Foundation

/// Request for `CoreBridge.createVideoProject`. Paths are relative to the project directory from `prepareVideoProjectDirectory`.
struct VideoCreateRequest: Encodable {
    var id: UUID?
    var title: String
    var width: Int
    var height: Int
    var frameRate: Int
    var duration: VideoTime
    /// The recorded MP4, for example `source.mp4`.
    var recordingPath: String
    /// Optional separate computer-audio WAV, for example `source.system.wav`.
    var computerAudioPath: String?
    /// Optional separate microphone WAV, for example `source.microphone.wav`.
    var microphoneAudioPath: String?
}

/// Request for `CoreBridge.importVideoAsset`. The source file is copied into the project; it is not moved or altered.
struct VideoImportRequest: Encodable {
    var project: VideoProject
    var kind: VideoAssetKind
    var sourcePath: String
    /// Source duration. Zero for images; Core rejects a zero duration for any other kind.
    var duration: VideoTime
}

private struct VideoAssetRequest: Encodable {
    var project: VideoProject
    var assetId: UUID
}

/// Encodes video JSON with millisecond dates, so a save keeps Core's creation time instead of truncating it to whole seconds.
enum VideoJSON {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            let milliseconds = Int64((date.timeIntervalSince1970 * 1000).rounded())
            let whole = Date(timeIntervalSince1970: TimeInterval(milliseconds / 1000))
            let digits = String(milliseconds % 1000)
            let fraction = String(repeating: "0", count: 3 - digits.count) + digits
            let base = String(whole.formatted(.iso8601).dropLast())
            try container.encode(base + "." + fraction + "Z")
        }
        return encoder
    }()
}

extension CoreBridge {
    private static func encodeVideo<Value: Encodable>(_ value: Value) throws -> String {
        try encode(value, using: VideoJSON.encoder)
    }

    /// Lists readable video projects under `<root>/videos`, newest first. Corrupt projects are skipped.
    static func listVideoProjects(root: URL) throws -> [VideoProjectSummary] {
        let response = root.path(percentEncoded: false).withCString { shnapp_list_video_projects($0) }
        return try decode([VideoProjectSummary].self, response)
    }

    /// Opens and validates one project. Throws if the directory is missing, the JSON is invalid, or an asset is missing.
    static func openVideoProject(root: URL, id: UUID) throws -> VideoProject {
        let response = root.path(percentEncoded: false).withCString { rootPath in
            id.uuidString.withCString { shnapp_open_video_project(rootPath, $0) }
        }
        return try decode(VideoProject.self, response)
    }

    /// Validates with Core and atomically replaces `project.json`. Assets must already exist in the project directory.
    static func saveVideoProject(root: URL, project: VideoProject) throws {
        let json = try encodeVideo(project)
        let response = root.path(percentEncoded: false).withCString { rootPath in
            json.withCString { shnapp_save_video_project(rootPath, $0) }
        }
        _ = try decode(Bool?.self, response)
    }

    /// Validates and saves a new project from media already in its directory, then returns it.
    static func createVideoProject(root: URL, request: VideoCreateRequest) throws -> VideoProject {
        let json = try encodeVideo(request)
        let response = root.path(percentEncoded: false).withCString { rootPath in
            json.withCString { shnapp_create_video_project(rootPath, $0) }
        }
        return try decode(VideoProject.self, response)
    }

    /// Creates the GUID-named project directory (if needed) and returns it, so a recorder can write its media there first.
    static func prepareVideoProjectDirectory(root: URL, id: UUID) throws -> URL {
        let response = root.path(percentEncoded: false).withCString { rootPath in
            id.uuidString.withCString { shnapp_prepare_video_project_directory(rootPath, $0) }
        }
        return URL(fileURLWithPath: try decode(String.self, response), isDirectory: true)
    }

    /// The project directory path. It is not created.
    static func videoProjectDirectory(root: URL, id: UUID) throws -> URL {
        let response = root.path(percentEncoded: false).withCString { rootPath in
            id.uuidString.withCString { shnapp_video_project_directory(rootPath, $0) }
        }
        return URL(fileURLWithPath: try decode(String.self, response), isDirectory: true)
    }

    /// Copies a source file into the project as a new immutable asset and returns it.
    /// Add the asset to the project and call `saveVideoProject` to make it part of the edit.
    static func importVideoAsset(root: URL, request: VideoImportRequest) throws -> VideoAsset {
        let json = try encodeVideo(request)
        let response = root.path(percentEncoded: false).withCString { rootPath in
            json.withCString { shnapp_import_video_asset(rootPath, $0) }
        }
        return try decode(VideoAsset.self, response)
    }

    /// The absolute path of an asset declared by `project`. Core rejects links and missing files.
    static func videoAssetURL(root: URL, project: VideoProject, assetId: UUID) throws -> URL {
        let json = try encodeVideo(VideoAssetRequest(project: project, assetId: assetId))
        let response = root.path(percentEncoded: false).withCString { rootPath in
            json.withCString { shnapp_video_asset_path(rootPath, $0) }
        }
        return URL(fileURLWithPath: try decode(String.self, response))
    }
}
