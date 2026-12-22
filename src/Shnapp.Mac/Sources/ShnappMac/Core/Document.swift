import Foundation

struct ImagePoint: Codable, Hashable {
    var x: Double
    var y: Double
}

struct ImageRect: Codable, Hashable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var right: Double { x + width }
    var bottom: Double { y + height }
}

struct ShnappSummary: Codable, Identifiable, Hashable {
    let id: UUID
    let title: String
    let createdAt: Date
    let captureKind: String
    let viewport: ImageRect
    let modifiedAt: Date
}

/// A JSON value kept verbatim so fields this app doesn't edit survive a save.
enum JSONValue: Codable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

struct AnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init(_ stringValue: String) {
        self.stringValue = stringValue
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        nil
    }
}

/// Character formatting over a UTF-16 range of the annotation's text, matching Core's TextStyleRun.
struct TextStyleRun: Codable, Hashable {
    var start: Int
    var length: Int
    var bold: Bool
    var italic: Bool
    var underline: Bool
}

/// One mark on the capture. Enum-valued fields stay as the Core's string names so unknown values survive.
struct Annotation: Codable, Identifiable, Equatable {
    static let defaultStroke: UInt32 = 0xFFE5484D
    private static let knownKeys: Set<String> = [
        "id", "kind", "start", "end", "rotationDegrees", "flipHorizontal", "flipVertical",
        "strokeArgb", "fillArgb", "stepTextArgb", "redactionMode", "strokeWidth", "hideOutline",
        "shapeKind", "startArrow", "endArrow", "startCap", "endCap", "linePattern", "linePoints",
        "allowCurves", "curveMidpoint", "text", "textStyleRuns", "textBoxWidth", "textBoxHeight",
        "textPadding", "textBorderArgb", "textBorderWidth", "textAlignment", "textVerticalAlignment",
        "textTruncation", "textLineHeight", "textLetterSpacing", "textTransform", "imagePngBase64",
        "imageSourceCrop", "isFlattened", "rasterizedBounds", "flattenOrder", "visibilityClip",
        "visibilityPolygon", "hiddenByCrop", "layerOrder", "fontFamily", "fontSize", "fontWeight",
        "italic", "stepDiameter", "stepExpandsCanvas", "stepNumber", "stepLabelFormat", "stepReset",
        "calloutNumber", "calloutSide", "calloutTextArgb", "magnifyZoom", "magnifyShape",
    ]

    var id: UUID
    var kind: String
    var start: ImagePoint
    var end: ImagePoint
    var rotationDegrees: Double = 0
    var flipHorizontal = false
    var flipVertical = false
    var strokeArgb: UInt32 = Annotation.defaultStroke
    var fillArgb: UInt32 = 0
    var stepTextArgb: UInt32 = 0
    var redactionMode = "Solid"
    var strokeWidth: Double = 3
    var hideOutline = false
    var shapeKind = "Rectangle"
    var startArrow = false
    var endArrow = false
    var startCap = "None"
    var endCap = "None"
    var linePattern = "Solid"
    var linePoints: [ImagePoint] = []
    var allowCurves = false
    var curveMidpoint: ImagePoint?
    var text = ""
    var textStyleRuns: [TextStyleRun] = []
    var textBoxWidth: Double = 0
    var textBoxHeight: Double = 0
    var textPadding: Double = 0
    var textBorderArgb: UInt32 = 0
    var textBorderWidth: Double = 0
    var textAlignment = "Left"
    var textVerticalAlignment = "Top"
    var textTruncation = "Clip"
    var textLineHeight: Double = 0
    var textLetterSpacing: Double = 0
    var textTransform = "None"
    var imagePngBase64: String?
    var imageSourceCrop: ImageRect?
    var isFlattened = false
    var rasterizedBounds: ImageRect?
    var flattenOrder = 0
    var visibilityClip: ImageRect?
    var visibilityPolygon: [ImagePoint] = []
    var hiddenByCrop = false
    var layerOrder = 0
    var fontFamily = "Helvetica Neue"
    var fontSize: Double = 18
    var fontWeight = 600
    var italic = false
    var stepDiameter: Double = 28
    var stepExpandsCanvas = false
    var stepNumber = 0
    var stepLabelFormat = "Decimal"
    var stepReset = false
    var calloutNumber = 0
    var calloutSide = "Left"
    var calloutTextArgb: UInt32 = 0
    var magnifyZoom: Double = 0
    var magnifyShape = "Ellipse"
    private var extra: [String: JSONValue] = [:]

    init(id: UUID = UUID(), kind: String, start: ImagePoint, end: ImagePoint) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        for key in container.allKeys where !Self.knownKeys.contains(key.stringValue) {
            extra[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
        }
        func read<T: Decodable>(_ key: String, _ fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: AnyKey(key))) ?? fallback
        }
        func optional<T: Decodable>(_ key: String) -> T? {
            try? container.decodeIfPresent(T.self, forKey: AnyKey(key))
        }
        id = try container.decode(UUID.self, forKey: AnyKey("id"))
        kind = try container.decode(String.self, forKey: AnyKey("kind"))
        start = try container.decode(ImagePoint.self, forKey: AnyKey("start"))
        end = try container.decode(ImagePoint.self, forKey: AnyKey("end"))
        rotationDegrees = read("rotationDegrees", 0)
        flipHorizontal = read("flipHorizontal", false)
        flipVertical = read("flipVertical", false)
        strokeArgb = read("strokeArgb", Annotation.defaultStroke)
        fillArgb = read("fillArgb", 0)
        stepTextArgb = read("stepTextArgb", 0)
        redactionMode = read("redactionMode", "Solid")
        strokeWidth = read("strokeWidth", 3)
        hideOutline = read("hideOutline", false)
        shapeKind = read("shapeKind", "Rectangle")
        startArrow = read("startArrow", false)
        endArrow = read("endArrow", false)
        startCap = read("startCap", "None")
        endCap = read("endCap", "None")
        linePattern = read("linePattern", "Solid")
        linePoints = read("linePoints", [])
        allowCurves = read("allowCurves", false)
        curveMidpoint = optional("curveMidpoint")
        text = read("text", "")
        textStyleRuns = read("textStyleRuns", [])
        textBoxWidth = read("textBoxWidth", 0)
        textBoxHeight = read("textBoxHeight", 0)
        textPadding = read("textPadding", 0)
        textBorderArgb = read("textBorderArgb", 0)
        textBorderWidth = read("textBorderWidth", 0)
        textAlignment = read("textAlignment", "Left")
        textVerticalAlignment = read("textVerticalAlignment", "Top")
        textTruncation = read("textTruncation", "Clip")
        textLineHeight = read("textLineHeight", 0)
        textLetterSpacing = read("textLetterSpacing", 0)
        textTransform = read("textTransform", "None")
        imagePngBase64 = optional("imagePngBase64")
        imageSourceCrop = optional("imageSourceCrop")
        isFlattened = read("isFlattened", false)
        rasterizedBounds = optional("rasterizedBounds")
        flattenOrder = read("flattenOrder", 0)
        visibilityClip = optional("visibilityClip")
        visibilityPolygon = read("visibilityPolygon", [])
        hiddenByCrop = read("hiddenByCrop", false)
        layerOrder = read("layerOrder", 0)
        fontFamily = read("fontFamily", "Helvetica Neue")
        fontSize = read("fontSize", 18)
        fontWeight = read("fontWeight", 600)
        italic = read("italic", false)
        stepDiameter = read("stepDiameter", 28)
        stepExpandsCanvas = read("stepExpandsCanvas", false)
        stepNumber = read("stepNumber", 0)
        stepLabelFormat = read("stepLabelFormat", "Decimal")
        stepReset = read("stepReset", false)
        calloutNumber = read("calloutNumber", 0)
        calloutSide = read("calloutSide", "Left")
        calloutTextArgb = read("calloutTextArgb", 0)
        magnifyZoom = read("magnifyZoom", 0)
        magnifyShape = read("magnifyShape", "Ellipse")
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        for (key, value) in extra {
            try container.encode(value, forKey: AnyKey(key))
        }
        try container.encode(id, forKey: AnyKey("id"))
        try container.encode(kind, forKey: AnyKey("kind"))
        try container.encode(start, forKey: AnyKey("start"))
        try container.encode(end, forKey: AnyKey("end"))
        try container.encode(rotationDegrees, forKey: AnyKey("rotationDegrees"))
        try container.encode(flipHorizontal, forKey: AnyKey("flipHorizontal"))
        try container.encode(flipVertical, forKey: AnyKey("flipVertical"))
        try container.encode(strokeArgb, forKey: AnyKey("strokeArgb"))
        try container.encode(fillArgb, forKey: AnyKey("fillArgb"))
        try container.encode(stepTextArgb, forKey: AnyKey("stepTextArgb"))
        try container.encode(redactionMode, forKey: AnyKey("redactionMode"))
        try container.encode(strokeWidth, forKey: AnyKey("strokeWidth"))
        try container.encode(hideOutline, forKey: AnyKey("hideOutline"))
        try container.encode(shapeKind, forKey: AnyKey("shapeKind"))
        try container.encode(startArrow, forKey: AnyKey("startArrow"))
        try container.encode(endArrow, forKey: AnyKey("endArrow"))
        try container.encode(startCap, forKey: AnyKey("startCap"))
        try container.encode(endCap, forKey: AnyKey("endCap"))
        try container.encode(linePattern, forKey: AnyKey("linePattern"))
        try container.encode(linePoints, forKey: AnyKey("linePoints"))
        try container.encode(allowCurves, forKey: AnyKey("allowCurves"))
        try container.encodeIfPresent(curveMidpoint, forKey: AnyKey("curveMidpoint"))
        try container.encode(text, forKey: AnyKey("text"))
        try container.encode(textStyleRuns, forKey: AnyKey("textStyleRuns"))
        try container.encode(textBoxWidth, forKey: AnyKey("textBoxWidth"))
        try container.encode(textBoxHeight, forKey: AnyKey("textBoxHeight"))
        try container.encode(textPadding, forKey: AnyKey("textPadding"))
        try container.encode(textBorderArgb, forKey: AnyKey("textBorderArgb"))
        try container.encode(textBorderWidth, forKey: AnyKey("textBorderWidth"))
        try container.encode(textAlignment, forKey: AnyKey("textAlignment"))
        try container.encode(textVerticalAlignment, forKey: AnyKey("textVerticalAlignment"))
        try container.encode(textTruncation, forKey: AnyKey("textTruncation"))
        try container.encode(textLineHeight, forKey: AnyKey("textLineHeight"))
        try container.encode(textLetterSpacing, forKey: AnyKey("textLetterSpacing"))
        try container.encode(textTransform, forKey: AnyKey("textTransform"))
        try container.encodeIfPresent(imagePngBase64, forKey: AnyKey("imagePngBase64"))
        try container.encodeIfPresent(imageSourceCrop, forKey: AnyKey("imageSourceCrop"))
        try container.encode(isFlattened, forKey: AnyKey("isFlattened"))
        try container.encodeIfPresent(rasterizedBounds, forKey: AnyKey("rasterizedBounds"))
        try container.encode(flattenOrder, forKey: AnyKey("flattenOrder"))
        try container.encodeIfPresent(visibilityClip, forKey: AnyKey("visibilityClip"))
        try container.encode(visibilityPolygon, forKey: AnyKey("visibilityPolygon"))
        try container.encode(hiddenByCrop, forKey: AnyKey("hiddenByCrop"))
        try container.encode(layerOrder, forKey: AnyKey("layerOrder"))
        try container.encode(fontFamily, forKey: AnyKey("fontFamily"))
        try container.encode(fontSize, forKey: AnyKey("fontSize"))
        try container.encode(fontWeight, forKey: AnyKey("fontWeight"))
        try container.encode(italic, forKey: AnyKey("italic"))
        try container.encode(stepDiameter, forKey: AnyKey("stepDiameter"))
        try container.encode(stepExpandsCanvas, forKey: AnyKey("stepExpandsCanvas"))
        try container.encode(stepNumber, forKey: AnyKey("stepNumber"))
        try container.encode(stepLabelFormat, forKey: AnyKey("stepLabelFormat"))
        try container.encode(stepReset, forKey: AnyKey("stepReset"))
        try container.encode(calloutNumber, forKey: AnyKey("calloutNumber"))
        try container.encode(calloutSide, forKey: AnyKey("calloutSide"))
        try container.encode(calloutTextArgb, forKey: AnyKey("calloutTextArgb"))
        try container.encode(magnifyZoom, forKey: AnyKey("magnifyZoom"))
        try container.encode(magnifyShape, forKey: AnyKey("magnifyShape"))
    }
}

struct ShnappDocument: Codable, Equatable {
    var schemaVersion: Int = 1
    var id: UUID
    var title: String
    var createdAt: Date
    var captureKind: String
    var pixelWidth: Int
    var pixelHeight: Int
    var crop: ImageRect?
    var baseImageCrop: ImageRect?
    var hideOriginalImage = false
    var expandedCanvasBounds: ImageRect?
    var hasWindowShadow: Bool = false
    var annotations: [Annotation] = []
}

extension ShnappDocument {
    /// Core omits default-valued fields such as hideOriginalImage, so a missing key means its default.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DocumentCodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        captureKind = try container.decode(String.self, forKey: .captureKind)
        pixelWidth = try container.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try container.decode(Int.self, forKey: .pixelHeight)
        crop = try container.decodeIfPresent(ImageRect.self, forKey: .crop)
        baseImageCrop = try container.decodeIfPresent(ImageRect.self, forKey: .baseImageCrop)
        hideOriginalImage = try container.decodeIfPresent(Bool.self, forKey: .hideOriginalImage) ?? false
        expandedCanvasBounds = try container.decodeIfPresent(ImageRect.self, forKey: .expandedCanvasBounds)
        hasWindowShadow = try container.decodeIfPresent(Bool.self, forKey: .hasWindowShadow) ?? false
        annotations = try container.decodeIfPresent([Annotation].self, forKey: .annotations) ?? []
    }
}

private enum DocumentCodingKeys: String, CodingKey {
    case schemaVersion, id, title, createdAt, captureKind, pixelWidth, pixelHeight, crop
    case baseImageCrop, hideOriginalImage, expandedCanvasBounds, hasWindowShadow, annotations
}

enum AnnotationKind: String {
    case text = "Text"
    case step = "Step"
    case line = "Line"
    case arrow = "Arrow"
    case rectangle = "Rectangle"
    case ellipse = "Ellipse"
    case redaction = "Redaction"
    case image = "Image"
    case callout = "Callout"
    case magnify = "Magnify"
    case shape = "Shape"
}

extension JSONDecoder {
    /// Decodes Core timestamps, which may carry up to seven fractional digits.
    static let shnapp: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = ShnappDate.parse(text) else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: decoder.codingPath,
                    debugDescription: "Unrecognized date: \(text)"))
            }
            return date
        }
        return decoder
    }()
}

extension JSONEncoder {
    static let shnapp: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date))
        }
        return encoder
    }()
}

enum ShnappDate {
    /// The Core writes up to seven fractional digits; Foundation accepts at most three.
    static func parse(_ text: String) -> Date? {
        let trimmed = text.replacing(#/(\.\d{3})\d+/#) { $0.1 }
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? fractional.parse(trimmed)) ?? (try? Date.ISO8601FormatStyle().parse(trimmed))
    }
}
