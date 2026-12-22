import CoreGraphics
import Foundation
import Observation
import SwiftUI

/// One card's thumbnail, observed on its own so a finished load redraws only that card.
@MainActor
@Observable
final class LibraryThumbnail {
    private(set) var image: CGImage?
    private(set) var isLoaded = false
    @ObservationIgnored private(set) var stamp: Date?
    @ObservationIgnored var lastUsed: UInt64 = 0
    @ObservationIgnored private var shownCount = 0

    var isShown: Bool {
        shownCount > 0
    }

    func finish(_ image: CGImage?, stamp: Date) {
        self.image = image
        self.stamp = stamp
        isLoaded = true
    }

    /// Frees the decoded image. The entry stays, so the card can load again when it next appears.
    func evict() {
        image = nil
        stamp = nil
        isLoaded = false
    }

    func beginShowing() {
        shownCount += 1
    }

    func endShowing() {
        shownCount = max(0, shownCount - 1)
    }
}

/// Caps how many thumbnails decode at once so a large library does not stall the disk or the core bridge.
actor ThumbnailLimiter {
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        available = limit
    }

    func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            available += 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}

struct LibraryThumbnailView: View {
    let thumbnail: LibraryThumbnail
    var inset: CGFloat = 6
    var isVideo = false

    var body: some View {
        ZStack {
            LibraryCheckerboard()
            if let image = thumbnail.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .padding(inset)
            } else if thumbnail.isLoaded {
                Image(systemName: "photo")
                    .font(.system(size: 22))
                    .foregroundStyle(ShnappColor.onSurfaceMuted)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            if isVideo {
                LibraryPlayBadge()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(LibraryLayout.thumbnailAspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: ShnappRadius.md))
        .overlay(RoundedRectangle(cornerRadius: ShnappRadius.md).strokeBorder(ShnappColor.border, lineWidth: 1))
        .onAppear { thumbnail.beginShowing() }
        .onDisappear { thumbnail.endShowing() }
    }
}

/// Shared geometry for the Library grid, list and their empty states.
enum LibraryLayout {
    static let thumbnailAspect: CGFloat = 1.6
    static let cardPadding: CGFloat = 8
    static let gridSpacing: CGFloat = 16
    static let contentPadding: CGFloat = 16
}

