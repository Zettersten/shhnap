import CoreGraphics
import Foundation

/// Outlines matching Core's BasicShapeGeometry, in canvas pixels.
enum BasicShapes {
    static let all = [
        "Rectangle", "Circle", "Ellipse", "Diamond", "RightBracket", "Triangle", "InvertedTriangle",
        "Pentagon", "Hexagon", "WideHexagon", "Octagon", "Parallelogram", "Trapezoid", "Star", "Plus",
        "UpArrow", "Semicircle", "RightTriangle", "TopLeftCorner", "TopRightCorner", "BottomLeftCorner",
        "BottomRightCorner", "UShape", "InvertedUShape",
    ]

    /// Open paths keep their end points separate and cannot have a fill.
    static func isClosed(_ kind: String) -> Bool {
        kind != "RightBracket"
    }

    static func outline(_ kind: String, in bounds: CGRect) -> [CGPoint] {
        guard bounds.width > 0, bounds.height > 0 else { return [] }
        switch kind {
        case "Circle":
            return ellipse(squareInside(bounds), segments: 96)
        case "Ellipse":
            return ellipse(bounds, segments: segmentCount(bounds))
        case "Star":
            return star(bounds)
        case "Semicircle":
            return semicircle(bounds)
        default:
            return polygon(bounds, unit: unitPolygon(kind))
        }
    }

    private static func unitPolygon(_ kind: String) -> [(CGFloat, CGFloat)] {
        switch kind {
        case "Diamond": [(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)]
        case "Triangle": [(0.5, 0), (1, 1), (0, 1)]
        case "InvertedTriangle": [(0, 0), (1, 0), (0.5, 1)]
        case "Pentagon": [(0.5, 0), (1, 0.38), (0.8, 1), (0.2, 1), (0, 0.38)]
        case "Hexagon": [(0.25, 0), (0.75, 0), (1, 0.5), (0.75, 1), (0.25, 1), (0, 0.5)]
        case "WideHexagon": [(0.15, 0), (0.85, 0), (1, 0.5), (0.85, 1), (0.15, 1), (0, 0.5)]
        case "Octagon": [(0.28, 0), (0.72, 0), (1, 0.28), (1, 0.72), (0.72, 1), (0.28, 1), (0, 0.72), (0, 0.28)]
        case "Parallelogram": [(0.25, 0), (1, 0), (0.75, 1), (0, 1)]
        case "Trapezoid": [(0.2, 0), (0.8, 0), (1, 1), (0, 1)]
        case "Plus": [(0.36, 0), (0.64, 0), (0.64, 0.36), (1, 0.36), (1, 0.64), (0.64, 0.64), (0.64, 1),
                      (0.36, 1), (0.36, 0.64), (0, 0.64), (0, 0.36), (0.36, 0.36)]
        case "UpArrow": [(0.5, 0), (1, 0.42), (0.76, 0.42), (0.76, 1), (0.24, 1), (0.24, 0.42), (0, 0.42)]
        case "RightTriangle": [(0, 0), (1, 1), (0, 1)]
        case "TopLeftCorner": [(0, 0), (1, 0), (1, 0.24), (0.24, 0.24), (0.24, 1), (0, 1)]
        case "TopRightCorner": [(0, 0), (1, 0), (1, 1), (0.76, 1), (0.76, 0.24), (0, 0.24)]
        case "BottomLeftCorner": [(0, 0), (0.24, 0), (0.24, 0.76), (1, 0.76), (1, 1), (0, 1)]
        case "BottomRightCorner": [(0.76, 0), (1, 0), (1, 1), (0, 1), (0, 0.76), (0.76, 0.76)]
        case "UShape": [(0, 0), (0.22, 0), (0.22, 0.72), (0.78, 0.72), (0.78, 0), (1, 0), (1, 1), (0, 1)]
        case "InvertedUShape": [(0, 0), (1, 0), (1, 1), (0.78, 1), (0.78, 0.28), (0.22, 0.28), (0.22, 1), (0, 1)]
        case "RightBracket": [(0, 0), (1, 0), (1, 1), (0, 1)]
        default: [(0, 0), (1, 0), (1, 1), (0, 1)]
        }
    }

    private static func polygon(_ bounds: CGRect, unit: [(CGFloat, CGFloat)]) -> [CGPoint] {
        unit.map { CGPoint(x: bounds.minX + $0.0 * bounds.width, y: bounds.minY + $0.1 * bounds.height) }
    }

    private static func squareInside(_ bounds: CGRect) -> CGRect {
        let side = min(bounds.width, bounds.height)
        return CGRect(x: bounds.minX + (bounds.width - side) / 2, y: bounds.minY + (bounds.height - side) / 2,
                      width: side, height: side)
    }

    private static func segmentCount(_ bounds: CGRect) -> Int {
        min(2048, max(64, Int(ceil(max(bounds.width, bounds.height) / 4))))
    }

    private static func ellipse(_ bounds: CGRect, segments: Int) -> [CGPoint] {
        let centerX = bounds.midX
        let centerY = bounds.midY
        return (0..<segments).map { index in
            let angle = CGFloat(index) * 2 * .pi / CGFloat(segments)
            return CGPoint(x: centerX + cos(angle) * bounds.width / 2, y: centerY + sin(angle) * bounds.height / 2)
        }
    }

    private static func semicircle(_ bounds: CGRect) -> [CGPoint] {
        let segments = min(1024, max(32, segmentCount(bounds) / 2))
        return (0...segments).map { index in
            let angle = CGFloat.pi - CGFloat(index) * .pi / CGFloat(segments)
            return CGPoint(x: bounds.midX + cos(angle) * bounds.width / 2,
                           y: bounds.maxY - sin(angle) * bounds.height)
        }
    }

    private static func star(_ bounds: CGRect) -> [CGPoint] {
        (0..<10).map { index in
            let radius: CGFloat = index % 2 == 0 ? 0.5 : 0.22
            let angle = -CGFloat.pi / 2 + CGFloat(index) * .pi / 5
            return CGPoint(x: bounds.midX + cos(angle) * bounds.width * radius,
                           y: bounds.midY + sin(angle) * bounds.height * radius)
        }
    }
}
