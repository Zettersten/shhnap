import SwiftUI

/// The stage backdrop, drawn in screen space so it stays put while the image zooms and pans. Transparent padding
/// shows it, and the export never includes it.
struct CanvasCheckerboard: View {
    private static let tile: CGFloat = 18

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ShnappColor.canvasBase))
            var tiles = Path()
            let columns = Int((size.width / Self.tile).rounded(.up))
            let rows = Int((size.height / Self.tile).rounded(.up))
            for row in 0..<rows {
                for column in stride(from: row % 2, to: columns, by: 2) {
                    tiles.addRect(CGRect(x: CGFloat(column) * Self.tile, y: CGFloat(row) * Self.tile,
                                         width: Self.tile, height: Self.tile))
                }
            }
            context.fill(tiles, with: .color(ShnappColor.canvasChecker))
        }
        .allowsHitTesting(false)
    }
}
