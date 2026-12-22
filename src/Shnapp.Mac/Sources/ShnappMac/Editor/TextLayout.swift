import AppKit
import SwiftUI

/// A run of text with one set of character styles, measured for wrapping.
struct TextSegment: Hashable {
    var text: String
    var bold: Bool
    var italic: Bool
    var underline: Bool
    var isSpace: Bool
    var width: CGFloat
}

struct TextLine {
    var segments: [TextSegment]
    var width: CGFloat
    /// The last line of a paragraph is never justified, as in DirectWrite.
    var endsParagraph = true
}

struct TextLayoutResult {
    var lines: [TextLine]
    var lineHeight: CGFloat
    var contentWidth: CGFloat
    var contentHeight: CGFloat
    var family: String
    var fontSize: CGFloat
    var baseBold: Bool
    var baseItalic: Bool
    var letterSpacing: CGFloat
}

enum TextMetrics {
    private static var fonts: [String: NSFont] = [:]
    private static var layouts: [String: TextLayoutResult] = [:]

    static func font(family: String, size: CGFloat, bold: Bool, italic: Bool) -> NSFont {
        let key = "\(family)|\(size)|\(bold)|\(italic)"
        if let cached = fonts[key] {
            return cached
        }
        var font = NSFont(name: family, size: size) ?? NSFont.systemFont(ofSize: size)
        if bold {
            font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        }
        if italic {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        fonts[key] = font
        return font
    }

    static func font(for annotation: Annotation) -> NSFont {
        font(family: annotation.fontFamily, size: CGFloat(annotation.fontSize),
             bold: annotation.fontWeight >= 600, italic: annotation.italic)
    }

    /// The rendered size of a text mark: its fixed box, or the measured text plus padding.
    static func size(for annotation: Annotation) -> CGSize {
        let padding = CGFloat(annotation.textPadding)
        if annotation.textBoxWidth > 0 {
            let width = CGFloat(annotation.textBoxWidth)
            if annotation.textBoxHeight > 0 {
                return CGSize(width: width, height: CGFloat(annotation.textBoxHeight))
            }
            let layout = layout(annotation, wrapWidth: max(1, width - 2 * padding), maxHeight: nil)
            return CGSize(width: width, height: ceil(layout.contentHeight + 2 * padding))
        }
        let layout = layout(annotation, wrapWidth: nil, maxHeight: nil)
        return CGSize(width: ceil(layout.contentWidth) + 2 + 2 * padding,
                      height: ceil(layout.contentHeight + 2 * padding))
    }

    static func naturalLineHeight(family: String, size: CGFloat, bold: Bool, italic: Bool) -> CGFloat {
        let font = font(family: family, size: size, bold: bold, italic: italic)
        return ceil(font.ascender - font.descender + font.leading)
    }

    static func transformed(_ text: String, mode: String) -> String {
        let result: String
        switch mode {
        case "Uppercase": result = text.uppercased()
        case "Lowercase": result = text.lowercased()
        case "TitleCase": result = text.capitalized
        default: return text
        }
        return result.utf16.count == text.utf16.count ? result : text
    }

    /// Wraps text into lines. Nil wrap width keeps explicit line breaks only.
    static func layout(_ annotation: Annotation, wrapWidth: CGFloat?, maxHeight: CGFloat?) -> TextLayoutResult {
        let family = annotation.fontFamily
        let size = CGFloat(annotation.fontSize)
        let baseBold = annotation.fontWeight >= 600
        let baseItalic = annotation.italic
        let spacing = CGFloat(annotation.textLetterSpacing)
        let lineHeight = annotation.textLineHeight > 0
            ? CGFloat(annotation.textLineHeight)
            : naturalLineHeight(family: family, size: size, bold: baseBold, italic: baseItalic)
        let key = [annotation.text, annotation.textTransform, family, "\(size)", "\(annotation.fontWeight)",
                   "\(baseItalic)", "\(annotation.textStyleRuns)", "\(wrapWidth ?? -1)",
                   "\(maxHeight ?? -1)", "\(annotation.textTruncation)", "\(lineHeight)", "\(spacing)"]
            .joined(separator: "\u{1F}")
        if let cached = layouts[key] {
            return cached
        }

        let text = transformed(annotation.text, mode: annotation.textTransform)
        var units: [(text: String, bold: Bool, italic: Bool, underline: Bool, isSpace: Bool, isBreak: Bool)] = []
        var offset = 0
        for character in text {
            let length = String(character).utf16.count
            let run = annotation.textStyleRuns.first { offset >= $0.start && offset < $0.start + $0.length }
            units.append((String(character), run?.bold ?? false, run?.italic ?? false,
                          run?.underline ?? false, character.isWhitespace && character != "\n",
                          character == "\n"))
            offset += length
        }

        func measure(_ value: String, bold: Bool, italic: Bool) -> CGFloat {
            let attributed = NSAttributedString(
                string: value,
                attributes: [.font: font(family: family, size: size, bold: bold || baseBold,
                                         italic: italic || baseItalic)])
            return attributed.size().width + spacing * CGFloat(value.count)
        }

        var paragraphs: [[TextSegment]] = [[]]
        for unit in units {
            if unit.isBreak {
                paragraphs.append([])
                continue
            }
            var paragraph = paragraphs[paragraphs.count - 1]
            if let last = paragraph.last, last.bold == unit.bold, last.italic == unit.italic,
               last.underline == unit.underline, last.isSpace == unit.isSpace {
                paragraph[paragraph.count - 1].text += unit.text
                paragraph[paragraph.count - 1].width = measure(paragraph[paragraph.count - 1].text,
                                                              bold: unit.bold, italic: unit.italic)
            } else {
                paragraph.append(TextSegment(text: unit.text, bold: unit.bold, italic: unit.italic,
                                             underline: unit.underline, isSpace: unit.isSpace,
                                             width: measure(unit.text, bold: unit.bold, italic: unit.italic)))
            }
            paragraphs[paragraphs.count - 1] = paragraph
        }

        var lines: [TextLine] = []
        for paragraph in paragraphs {
            lines.append(contentsOf: wrap(paragraph, width: wrapWidth, measure: measure))
        }
        if lines.isEmpty {
            lines = [TextLine(segments: [], width: 0)]
        }

        if let maxHeight, annotation.textTruncation == "EndEllipsis", let wrapWidth {
            let capacity = max(1, Int(floor((maxHeight + 0.5) / lineHeight)))
            if lines.count > capacity {
                lines = Array(lines.prefix(capacity))
                lines[capacity - 1] = ellipsized(lines[capacity - 1], width: wrapWidth, measure: measure)
            }
        }

        let contentWidth = lines.map(\.width).max() ?? 0
        let result = TextLayoutResult(
            lines: lines, lineHeight: lineHeight, contentWidth: contentWidth,
            contentHeight: CGFloat(lines.count) * lineHeight, family: family, fontSize: size,
            baseBold: baseBold, baseItalic: baseItalic, letterSpacing: spacing)
        if layouts.count > 400 {
            layouts.removeAll()
        }
        layouts[key] = result
        return result
    }

    private static func wrap(_ paragraph: [TextSegment], width: CGFloat?,
                             measure: (String, Bool, Bool) -> CGFloat) -> [TextLine] {
        guard let width else {
            return [makeLine(paragraph)]
        }
        var lines: [TextLine] = []
        var current: [TextSegment] = []
        var currentWidth: CGFloat = 0

        func flush() {
            var line = makeLine(current)
            line.endsParagraph = false
            lines.append(line)
            current = []
            currentWidth = 0
        }

        for segment in paragraph {
            if segment.isSpace {
                current.append(segment)
                currentWidth += segment.width
                continue
            }
            if currentWidth + segment.width <= width {
                current.append(segment)
                currentWidth += segment.width
                continue
            }
            if current.contains(where: { !$0.isSpace }) {
                flush()
            } else {
                current = []
                currentWidth = 0
            }
            if segment.width <= width {
                current.append(segment)
                currentWidth += segment.width
                continue
            }
            // A word wider than the box breaks between characters.
            for character in segment.text {
                let piece = String(character)
                let pieceWidth = measure(piece, segment.bold, segment.italic)
                if currentWidth + pieceWidth > width, current.contains(where: { !$0.isSpace }) {
                    flush()
                }
                current.append(TextSegment(text: piece, bold: segment.bold, italic: segment.italic,
                                           underline: segment.underline, isSpace: false, width: pieceWidth))
                currentWidth += pieceWidth
            }
        }
        lines.append(makeLine(current))
        return lines
    }

    private static func makeLine(_ segments: [TextSegment]) -> TextLine {
        var trimmed = segments
        while let last = trimmed.last, last.isSpace {
            trimmed.removeLast()
        }
        return TextLine(segments: trimmed, width: trimmed.reduce(0) { $0 + $1.width })
    }

    private static func ellipsized(_ line: TextLine, width: CGFloat,
                                   measure: (String, Bool, Bool) -> CGFloat) -> TextLine {
        let ellipsis = "…"
        var characters: [(String, TextSegment)] = line.segments.flatMap { segment in
            segment.text.map { (String($0), segment) }
        }
        func rebuild(_ items: [(String, TextSegment)]) -> TextLine {
            var segments: [TextSegment] = []
            for (value, source) in items {
                if var last = segments.last, last.bold == source.bold, last.italic == source.italic,
                   last.underline == source.underline {
                    last.text += value
                    segments[segments.count - 1] = last
                } else {
                    segments.append(TextSegment(text: value, bold: source.bold, italic: source.italic,
                                                underline: source.underline, isSpace: false, width: 0))
                }
            }
            for index in segments.indices {
                segments[index].width = measure(segments[index].text, segments[index].bold, segments[index].italic)
            }
            return makeLine(segments)
        }
        let style = line.segments.last ?? TextSegment(text: "", bold: false, italic: false, underline: false,
                                                      isSpace: false, width: 0)
        while !characters.isEmpty {
            let candidate = rebuild(characters + [(ellipsis, style)])
            if candidate.width <= width {
                return candidate
            }
            characters.removeLast()
        }
        return rebuild([(ellipsis, style)])
    }
}
