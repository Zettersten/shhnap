import Foundation

enum LibraryFormat {
    static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    /// Short date for dense cards, as the Windows grid shows it.
    static func gridDate(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func dimensions(_ summary: ShnappSummary) -> String {
        "\(Int(summary.viewport.width)) × \(Int(summary.viewport.height))"
    }

    static func gridDimensions(_ summary: ShnappSummary) -> String {
        "\(Int(summary.viewport.width))×\(Int(summary.viewport.height))"
    }

    static func count(_ count: Int, singular: String, plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }

    /// Matches the Windows ShnappMetadata.FormatFileSize: binary units with at most one decimal, such as "476.5 KB".
    static func size(_ bytes: Int64?) -> String {
        guard let bytes else { return "—" }
        guard bytes >= 1024 else { return "\(bytes) B" }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(bytes) / 1024
        var index = 0
        while value >= 1024 && index < units.count - 1 {
            value /= 1024
            index += 1
        }
        let text = String(format: "%.1f", value)
        return "\(text.hasSuffix(".0") ? String(text.dropLast(2)) : text) \(units[index])"
    }
}
