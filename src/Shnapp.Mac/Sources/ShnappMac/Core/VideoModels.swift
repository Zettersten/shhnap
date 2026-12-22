import Foundation

/// Mirrors Core's VideoAssetKind. Raw values are the names Core writes.
enum VideoAssetKind: String, Codable, CaseIterable, Sendable {
    case recording = "Recording"
    case computerAudio = "ComputerAudio"
    case microphoneAudio = "MicrophoneAudio"
    case importedAudio = "ImportedAudio"
    case image = "Image"
    case importedVideo = "ImportedVideo"
}

/// Mirrors Core's VideoOverlayShape.
enum VideoOverlayShape: String, Codable, CaseIterable, Sendable {
    case rectangle = "Rectangle"
    case square = "Square"
    case circle = "Circle"
    case squircle = "Squircle"
    case oval = "Oval"
    case roundedRectangle = "RoundedRectangle"
}

/// Mirrors Core's VideoTextAlignment.
enum VideoTextAlignment: String, Codable, CaseIterable, Sendable {
    case left = "Left"
    case center = "Center"
    case right = "Right"
}

/// Mirrors Core's VideoTransitionLane.
enum VideoTransitionLane: String, Codable, CaseIterable, Sendable {
    case video = "Video"
    case image = "Image"
    case text = "Text"
    case videoOverlay = "VideoOverlay"
}

/// Mirrors Core's VideoTransitionEffect.
enum VideoTransitionEffect: String, Codable, CaseIterable, Sendable {
    case fade = "Fade"
    case dipToBlack = "DipToBlack"
    case dipToWhite = "DipToWhite"
    case slideLeft = "SlideLeft"
    case slideRight = "SlideRight"
    case slideUp = "SlideUp"
    case slideDown = "SlideDown"
    case zoomIn = "ZoomIn"
    case zoomOut = "ZoomOut"
}

extension UUID {
    /// Core's Guid.Empty: the primary video lane's layer identifier, and "no layer" in older projects.
    static let coreEmpty = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
}

private extension KeyedDecodingContainer {
    /// Decodes a key Core may omit in older project files, substituting Core's default.
    func value<T: Decodable>(_ type: T.Type, _ key: Key, default fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}

/// An immutable media file inside the project directory. Core fixes the file's kind and path.
struct VideoAsset: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var kind: VideoAssetKind
    /// Forward-slash path beneath the project directory, for example `source.mp4` or `assets/<N>.mp4`.
    var relativePath: String
    /// Source duration; zero for still images.
    var duration: VideoTime
    /// The original file name shown to the user for imported media.
    var displayName: String? = nil
}

/// A source interval on the primary video lane. Core rejects overlaps and fades longer than the clip.
struct VideoSegment: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var assetId: UUID
    var start: VideoTime
    var sourceIn: VideoTime
    var sourceOut: VideoTime
    var fadeIn: VideoTime = .zero
    var fadeOut: VideoTime = .zero

    var duration: VideoTime { sourceOut - sourceIn }
    var end: VideoTime { start + duration }
}

/// Position and size in output-video pixels, or normalized source coordinates for a crop.
struct VideoRect: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

/// A video clip on a layer above the primary lane.
struct VideoOverlay: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var assetId: UUID
    var start: VideoTime
    var sourceIn: VideoTime
    var sourceOut: VideoTime
    var bounds: VideoRect
    var zIndex: Int = 0
    var layerId: UUID = .coreEmpty
    /// Normalized crop of the source frame; nil uses the full frame.
    var sourceCrop: VideoRect? = nil
    var shape: VideoOverlayShape = .rectangle
    var shapeOriginalBounds: VideoRect? = nil
    var shapeOriginalCrop: VideoRect? = nil

    var duration: VideoTime { sourceOut - sourceIn }
    var end: VideoTime { start + duration }
}

/// An audio interval from a recorded stem or imported audio.
struct VideoAudioSegment: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var assetId: UUID
    var start: VideoTime
    var sourceIn: VideoTime
    var sourceOut: VideoTime
    /// Linear volume multiplier from 0 to 4.
    var gain: Double = 1
    var muted: Bool = false

    var duration: VideoTime { sourceOut - sourceIn }
    var end: VideoTime { start + duration }
}

/// A still image shown for a bounded time.
struct VideoImageOverlay: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var assetId: UUID
    var start: VideoTime
    var duration: VideoTime
    var bounds: VideoRect
    var zIndex: Int = 0
    var layerId: UUID = .coreEmpty
    var sourceCrop: VideoRect? = nil

    var end: VideoTime { start + duration }
}

/// Text shown for a bounded time. Core requires `#RRGGBB` for `color`; the background and border may also be `#AARRGGBB`.
struct VideoTextOverlay: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var start: VideoTime
    var duration: VideoTime
    var text: String
    var bounds: VideoRect
    var fontSize: Double = 48
    var color: String = "#FFFFFF"
    var alignment: VideoTextAlignment = .center
    var zIndex: Int = 0
    var fontFamily: String = "Segoe UI Variable Display"
    var bold: Bool = false
    var italic: Bool = false
    var backgroundColor: String? = nil
    var padding: Double = 0
    var borderColor: String? = nil
    var borderThickness: Double = 0
    var cornerRadius: Double = 0
    var layerId: UUID = .coreEmpty

    var end: VideoTime { start + duration }
}

/// A transition centered on a cut between two touching clips on one lane.
struct VideoTransition: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var lane: VideoTransitionLane
    var outgoingId: UUID
    var incomingId: UUID
    var effect: VideoTransitionEffect
    var duration: VideoTime
}

/// A complete, nondestructive video project as stored in `project.json`. Core validates it on save.
struct VideoProject: Codable, Identifiable, Hashable, Sendable {
    /// Core's current schema version; Core rejects any other value.
    var schemaVersion: Int = 1
    var id: UUID
    var title: String
    /// Creation time in UTC. Core requires a zero offset.
    var createdAt: Date
    var width: Int
    var height: Int
    /// 30, 60, or 120 frames per second.
    var frameRate: Int = 30
    var assets: [VideoAsset]
    var videoSegments: [VideoSegment]
    var audioSegments: [VideoAudioSegment]
    var imageOverlays: [VideoImageOverlay]
    var textOverlays: [VideoTextOverlay] = []
    var transitions: [VideoTransition] = []
    var videoOverlays: [VideoOverlay] = []
    /// Layers hidden from preview and export; `UUID.coreEmpty` is the primary video lane.
    var hiddenLayerIds: [UUID] = []
    /// Explicit top-to-bottom track order; empty keeps Core's default order.
    var trackOrder: [UUID] = []
    var lockedTrackIds: [UUID] = []

    /// End of the last visible or audible item, matching Core's computed Duration.
    var duration: VideoTime {
        let ends = videoSegments.map(\.end) + videoOverlays.map(\.end) + audioSegments.map(\.end)
            + imageOverlays.map(\.end) + textOverlays.map(\.end)
        return ends.max() ?? .zero
    }

    func asset(id: UUID) -> VideoAsset? {
        assets.first { $0.id == id }
    }
}

/// Small metadata used by a video library list, without reading media files.
struct VideoProjectSummary: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var title: String
    var createdAt: Date
    var duration: VideoTime
    var width: Int
    var height: Int
    var recordingRelativePath: String
}

// Core omits optional keys in older project files and writes every key it has, so decoding tolerates missing keys.
extension VideoSegment {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        assetId = try container.decode(UUID.self, forKey: .assetId)
        start = try container.decode(VideoTime.self, forKey: .start)
        sourceIn = try container.decode(VideoTime.self, forKey: .sourceIn)
        sourceOut = try container.decode(VideoTime.self, forKey: .sourceOut)
        fadeIn = try container.value(VideoTime.self, .fadeIn, default: .zero)
        fadeOut = try container.value(VideoTime.self, .fadeOut, default: .zero)
    }
}

extension VideoOverlay {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        assetId = try container.decode(UUID.self, forKey: .assetId)
        start = try container.decode(VideoTime.self, forKey: .start)
        sourceIn = try container.decode(VideoTime.self, forKey: .sourceIn)
        sourceOut = try container.decode(VideoTime.self, forKey: .sourceOut)
        bounds = try container.decode(VideoRect.self, forKey: .bounds)
        zIndex = try container.value(Int.self, .zIndex, default: 0)
        layerId = try container.value(UUID.self, .layerId, default: .coreEmpty)
        sourceCrop = try container.decodeIfPresent(VideoRect.self, forKey: .sourceCrop)
        shape = try container.value(VideoOverlayShape.self, .shape, default: .rectangle)
        shapeOriginalBounds = try container.decodeIfPresent(VideoRect.self, forKey: .shapeOriginalBounds)
        shapeOriginalCrop = try container.decodeIfPresent(VideoRect.self, forKey: .shapeOriginalCrop)
    }
}

extension VideoAudioSegment {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        assetId = try container.decode(UUID.self, forKey: .assetId)
        start = try container.decode(VideoTime.self, forKey: .start)
        sourceIn = try container.decode(VideoTime.self, forKey: .sourceIn)
        sourceOut = try container.decode(VideoTime.self, forKey: .sourceOut)
        gain = try container.value(Double.self, .gain, default: 1)
        muted = try container.value(Bool.self, .muted, default: false)
    }
}

extension VideoImageOverlay {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        assetId = try container.decode(UUID.self, forKey: .assetId)
        start = try container.decode(VideoTime.self, forKey: .start)
        duration = try container.decode(VideoTime.self, forKey: .duration)
        bounds = try container.decode(VideoRect.self, forKey: .bounds)
        zIndex = try container.value(Int.self, .zIndex, default: 0)
        layerId = try container.value(UUID.self, .layerId, default: .coreEmpty)
        sourceCrop = try container.decodeIfPresent(VideoRect.self, forKey: .sourceCrop)
    }
}

extension VideoTextOverlay {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        start = try container.decode(VideoTime.self, forKey: .start)
        duration = try container.decode(VideoTime.self, forKey: .duration)
        text = try container.decode(String.self, forKey: .text)
        bounds = try container.decode(VideoRect.self, forKey: .bounds)
        fontSize = try container.value(Double.self, .fontSize, default: 48)
        color = try container.value(String.self, .color, default: "#FFFFFF")
        alignment = try container.value(VideoTextAlignment.self, .alignment, default: .center)
        zIndex = try container.value(Int.self, .zIndex, default: 0)
        fontFamily = try container.value(String.self, .fontFamily, default: "Segoe UI Variable Display")
        bold = try container.value(Bool.self, .bold, default: false)
        italic = try container.value(Bool.self, .italic, default: false)
        backgroundColor = try container.decodeIfPresent(String.self, forKey: .backgroundColor)
        padding = try container.value(Double.self, .padding, default: 0)
        borderColor = try container.decodeIfPresent(String.self, forKey: .borderColor)
        borderThickness = try container.value(Double.self, .borderThickness, default: 0)
        cornerRadius = try container.value(Double.self, .cornerRadius, default: 0)
        layerId = try container.value(UUID.self, .layerId, default: .coreEmpty)
    }
}

extension VideoProject {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.value(Int.self, .schemaVersion, default: 1)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        width = try container.decode(Int.self, forKey: .width)
        height = try container.decode(Int.self, forKey: .height)
        frameRate = try container.value(Int.self, .frameRate, default: 30)
        assets = try container.decode([VideoAsset].self, forKey: .assets)
        videoSegments = try container.decode([VideoSegment].self, forKey: .videoSegments)
        audioSegments = try container.value([VideoAudioSegment].self, .audioSegments, default: [])
        imageOverlays = try container.value([VideoImageOverlay].self, .imageOverlays, default: [])
        textOverlays = try container.value([VideoTextOverlay].self, .textOverlays, default: [])
        transitions = try container.value([VideoTransition].self, .transitions, default: [])
        videoOverlays = try container.value([VideoOverlay].self, .videoOverlays, default: [])
        hiddenLayerIds = try container.value([UUID].self, .hiddenLayerIds, default: [])
        trackOrder = try container.value([UUID].self, .trackOrder, default: [])
        lockedTrackIds = try container.value([UUID].self, .lockedTrackIds, default: [])
    }
}
