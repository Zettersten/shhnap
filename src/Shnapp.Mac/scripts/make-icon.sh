#!/usr/bin/env bash
# Regenerates the macOS icon assets in Resources from the repo's brand sources:
#   AppIcon.icns        app icon on the macOS grid (824 px tile on a 1024 canvas)
#   MenuBarIcon.png     18 pt template glyph, alpha-only, 1x
#   MenuBarIcon@2x.png  same glyph at 2x
#   ShnappLogo.png      in-app wordmark, copied from the Windows asset
# Only Command Line Tools are needed: the drawing helper is compiled with swiftc.
# Set SHNAPP_BRAND_DIR to a directory that holds icon.png when running from a
# copy of the repo that lacks the root-level brand images.
set -euo pipefail

mac_dir="$(cd "$(dirname "$0")/.." && pwd)"
repo_dir="$(cd "$mac_dir/../.." && pwd)"
brand_dir="${SHNAPP_BRAND_DIR:-$repo_dir}"
resources_dir="$mac_dir/Resources"
mark="$brand_dir/icon.png"
logo="$brand_dir/src/Shnapp.App/Assets/ShnappLogo.png"
background="${SHNAPP_ICON_BACKGROUND:-light}"

for source in "$mark" "$logo"; do
    [[ -f "$source" ]] || { echo "make-icon: missing source $source" >&2; exit 1; }
done

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cat > "$work_dir/make-icon.swift" <<'SWIFT'
import CoreGraphics
import Foundation
import ImageIO

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("make-icon: \(message)\n".utf8))
    exit(1)
}

let args = CommandLine.arguments
guard args.count == 5 else {
    fail("usage: make-icon <mark.png> <iconset-dir> <out-dir> <light|gradient|dark>")
}
let markPath = args[1]
let iconsetDir = args[2]
let outDir = args[3]
let background = args[4]

func loadImage(_ path: String) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fail("cannot read \(path)")
    }
    return image
}

func writePNG(_ image: CGImage, _ path: String) {
    guard let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) else {
        fail("cannot write \(path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    if !CGImageDestinationFinalize(destination) {
        fail("cannot write \(path)")
    }
}

func makeContext(_ size: Int) -> CGContext {
    guard let context = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fail("cannot create \(size) px context")
    }
    context.interpolationQuality = .high
    return context
}

func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

// Apple's grid: 1024 canvas, 824 px rounded tile, mark drawn inside its safe area.
// The tile is a superellipse (n = 5) to approximate the continuous macOS corner.
func tilePath() -> CGPath {
    let center: CGFloat = 512
    let radius: CGFloat = 412
    let exponent: CGFloat = 5
    let path = CGMutablePath()
    let steps = 720
    for step in 0..<steps {
        let angle = CGFloat(step) / CGFloat(steps) * 2 * .pi
        let cosine = cos(angle)
        let sine = sin(angle)
        let x = center + radius * (cosine < 0 ? -1 : 1) * pow(abs(cosine), 2 / exponent)
        let y = center + radius * (sine < 0 ? -1 : 1) * pow(abs(sine), 2 / exponent)
        if step == 0 {
            path.move(to: CGPoint(x: x, y: y))
        } else {
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
    path.closeSubpath()
    return path
}

func backgroundColors() -> (colors: [CGColor], start: CGPoint, end: CGPoint) {
    switch background {
    case "light":
        return ([rgb(0xFFFFFF), rgb(0xEDF1F6)], CGPoint(x: 512, y: 924), CGPoint(x: 512, y: 100))
    case "gradient":
        return ([rgb(0x35C8FF), rgb(0x0A84FF), rgb(0x7C5CFF)], CGPoint(x: 100, y: 924), CGPoint(x: 924, y: 100))
    case "dark":
        return ([rgb(0x2B313B), rgb(0x171A1F)], CGPoint(x: 512, y: 924), CGPoint(x: 512, y: 100))
    default:
        fail("unknown background \(background)")
    }
}

let mark = loadImage(markPath)
let markAspect = CGFloat(mark.height) / CGFloat(mark.width)

func drawAppIcon(size: Int) -> CGImage {
    let context = makeContext(size)
    let scale = CGFloat(size) / 1024
    let tile = tilePath()
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 20 * scale, color: rgb(0x000000, alpha: 0.28))
    context.scaleBy(x: scale, y: scale)
    context.addPath(tile)
    context.setFillColor(rgb(0xFFFFFF))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.scaleBy(x: scale, y: scale)
    context.addPath(tile)
    context.clip()
    let palette = backgroundColors()
    let gradient = CGGradient(colorsSpace: space, colors: palette.colors as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: palette.start, end: palette.end, options: [])
    context.restoreGState()

    context.saveGState()
    context.scaleBy(x: scale, y: scale)
    context.addPath(tile)
    context.setStrokeColor(rgb(0x000000, alpha: 0.08))
    context.setLineWidth(3)
    context.strokePath()
    context.restoreGState()

    let markWidth: CGFloat = 640
    let markHeight = markWidth * markAspect
    context.saveGState()
    context.scaleBy(x: scale, y: scale)
    context.draw(mark, in: CGRect(x: 512 - markWidth / 2, y: 512 - markHeight / 2, width: markWidth, height: markHeight))
    context.restoreGState()

    return context.makeImage()!
}

// Template glyph: the mark's alpha as a black silhouette. Colour is dropped so
// macOS can tint the image for light and dark menu bars.
func drawMenuBarGlyph(size: Int) -> CGImage {
    let context = makeContext(size)
    let inset = CGFloat(size) / 18
    let width = CGFloat(size) - 2 * inset
    let height = width * markAspect
    context.draw(mark, in: CGRect(x: inset, y: (CGFloat(size) - height) / 2, width: width, height: height))

    let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
    let bytesPerRow = context.bytesPerRow
    for y in 0..<size {
        for x in 0..<size {
            let offset = y * bytesPerRow + x * 4
            let alpha = Double(bytes[offset + 3]) / 255
            let boosted = UInt8(min(255, (pow(alpha, 0.6) * 255).rounded()))
            bytes[offset] = 0
            bytes[offset + 1] = 0
            bytes[offset + 2] = 0
            bytes[offset + 3] = boosted
        }
    }
    return context.makeImage()!
}

try? FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)
let iconsetSizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, size) in iconsetSizes {
    writePNG(drawAppIcon(size: size), "\(iconsetDir)/\(name).png")
}
writePNG(drawMenuBarGlyph(size: 18), "\(outDir)/MenuBarIcon.png")
writePNG(drawMenuBarGlyph(size: 36), "\(outDir)/MenuBarIcon@2x.png")
SWIFT

swiftc -swift-version 5 -O "$work_dir/make-icon.swift" -o "$work_dir/make-icon"
"$work_dir/make-icon" "$mark" "$work_dir/AppIcon.iconset" "$resources_dir" "$background"
iconutil -c icns "$work_dir/AppIcon.iconset" -o "$resources_dir/AppIcon.icns"
cp "$logo" "$resources_dir/ShnappLogo.png"

echo "Wrote icon assets to $resources_dir"
