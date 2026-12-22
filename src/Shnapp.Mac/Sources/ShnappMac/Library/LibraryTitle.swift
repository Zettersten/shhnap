import Foundation

enum LibraryTitleError: LocalizedError {
    case invalid

    var errorDescription: String? {
        "Use a title of 1–120 characters without line breaks or control characters."
    }
}

/// The Core's ShnappTitles rules: trimmed, 1–120 UTF-16 units, no control characters.
enum LibraryTitle {
    static let maximumLength = 120

    static func normalize(_ title: String) throws -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...maximumLength).contains(trimmed.utf16.count), !containsControl(trimmed) else {
            throw LibraryTitleError.invalid
        }
        return trimmed
    }

    /// The reason a title cannot be saved, or nil when it can.
    static func problem(with title: String) -> String? {
        do {
            _ = try normalize(title)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// "Title copy", "Title copy 2", ... shortened so the result fits the length limit.
    static func copyTitle(of original: String, existing: [String]) -> String {
        let taken = Set(existing.map { $0.lowercased() })
        let stem = original.trimmingCharacters(in: .whitespacesAndNewlines)
        var number = 1
        while true {
            let suffix = number == 1 ? " copy" : " copy \(number)"
            let candidate = prefix(stem, utf16Limit: maximumLength - suffix.utf16.count) + suffix
            if !taken.contains(candidate.lowercased()) {
                return candidate
            }
            number += 1
        }
    }

    /// A name safe to use as a file name for sharing.
    static func fileStem(for title: String) -> String {
        let cleaned = title
            .components(separatedBy: CharacterSet(charactersIn: "/\\:"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Shnapp" : cleaned
    }

    private static func containsControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    private static func prefix(_ text: String, utf16Limit: Int) -> String {
        var result = ""
        for character in text {
            guard result.utf16.count + character.utf16.count <= utf16Limit else { break }
            result.append(character)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
