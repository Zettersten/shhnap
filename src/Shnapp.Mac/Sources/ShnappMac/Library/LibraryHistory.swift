import Foundation
import Observation

enum LibraryDestination: Hashable {
    case library(LibraryKind)
    case shnapp(UUID)
}

/// Back and forward over library views and opened shnapps.
@MainActor
@Observable
final class LibraryHistory {
    private static let limit = 200
    private(set) var entries: [LibraryDestination]
    private(set) var position = 0

    init(initial: LibraryDestination) {
        entries = [initial]
    }

    var canGoBack: Bool { position > 0 }
    var canGoForward: Bool { position < entries.count - 1 }

    /// A new visit drops any forward history, as a browser does.
    func visit(_ destination: LibraryDestination) {
        guard destination != entries[position] else { return }
        entries = Array(entries[...position]) + [destination]
        if entries.count > Self.limit {
            entries.removeFirst(entries.count - Self.limit)
        }
        position = entries.count - 1
    }

    func back() -> LibraryDestination? {
        guard canGoBack else { return nil }
        position -= 1
        return entries[position]
    }

    func forward() -> LibraryDestination? {
        guard canGoForward else { return nil }
        position += 1
        return entries[position]
    }
}
