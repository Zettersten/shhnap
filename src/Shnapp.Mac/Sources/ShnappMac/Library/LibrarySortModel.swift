import Foundation
import Observation

enum LibrarySortKey: String, CaseIterable, Identifiable {
    case date, name, fileSize, dimensions

    var id: String { rawValue }

    /// Menu wording follows the Windows sort flyout.
    var label: String {
        switch self {
        case .date: "Date"
        case .name: "Name"
        case .fileSize: "File size"
        case .dimensions: "Dimensions (pixel area)"
        }
    }

    /// Newest, largest and biggest first; names start from A.
    var defaultDescending: Bool {
        self != .name
    }
}

/// The gallery's chosen sort, kept out of the views so it can be tested on its own.
@MainActor
@Observable
final class LibrarySortModel {
    var key: LibrarySortKey = .date
    var descending = true

    /// The sort pill's wording, from the Windows LibrarySortLabel.
    var pillLabel: String {
        switch (key, descending) {
        case (.date, true): "Newest first"
        case (.date, false): "Oldest first"
        case (.name, true): "Name Z–A"
        case (.name, false): "Name A–Z"
        case (.fileSize, true): "Largest files"
        case (.fileSize, false): "Smallest files"
        case (.dimensions, true): "Largest dimensions"
        case (.dimensions, false): "Smallest dimensions"
        }
    }

    /// Selecting the active key flips the direction; selecting another key adopts its default direction.
    func choose(_ chosen: LibrarySortKey) {
        if chosen == key {
            descending.toggle()
        } else {
            key = chosen
            descending = chosen.defaultDescending
        }
    }

    func sorted(_ items: [ShnappSummary], fileSizes: [UUID: Int64]) -> [ShnappSummary] {
        items.sorted { lhs, rhs in
            let order = Self.compare(lhs, rhs, by: key, fileSizes: fileSizes)
            if order != 0 {
                return descending ? order > 0 : order < 0
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    static func compare(
        _ lhs: ShnappSummary,
        _ rhs: ShnappSummary,
        by key: LibrarySortKey,
        fileSizes: [UUID: Int64]
    ) -> Int {
        switch key {
        case .date:
            return ordered(lhs.createdAt, rhs.createdAt)
        case .name:
            switch lhs.title.localizedStandardCompare(rhs.title) {
            case .orderedAscending: return -1
            case .orderedDescending: return 1
            case .orderedSame: return 0
            }
        case .fileSize:
            return ordered(fileSizes[lhs.id] ?? 0, fileSizes[rhs.id] ?? 0)
        case .dimensions:
            let left = lhs.viewport
            let right = rhs.viewport
            let area = ordered(left.width * left.height, right.width * right.height)
            return area != 0 ? area : ordered(left.width, right.width)
        }
    }

    private static func ordered<Value: Comparable>(_ lhs: Value, _ rhs: Value) -> Int {
        lhs < rhs ? -1 : (lhs > rhs ? 1 : 0)
    }
}
