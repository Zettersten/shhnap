import SwiftUI

/// Concise empty state with the brand mark, Windows wording and quick-start actions (DESIGN.md "Empty states").
struct LibraryQuickStart: View {
    var body: some View {
        VStack(spacing: ShnappSpacing.large) {
            LibraryBrandMark()
            VStack(spacing: ShnappSpacing.small) {
                Text("Capture. Record. Create.")
                    .font(ShnappFont.headlineLarge)
                    .foregroundStyle(ShnappColor.onSurface)
                    .multilineTextAlignment(.center)
                Text("Capture screenshots and video. Annotate images, trim clips, and keep it all in one library.")
                    .font(ShnappFont.bodyLarge)
                    .foregroundStyle(ShnappColor.onSurfaceSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
            }
            GlassEffectContainer(spacing: ShnappSpacing.small) {
                HStack(spacing: ShnappSpacing.small) {
                    Button("Capture a region") { CaptureCoordinator.shared.start(.region) }
                        .buttonStyle(.glassProminent)
                    Button("Capture window") { CaptureCoordinator.shared.start(.window) }
                        .buttonStyle(.glass)
                    Button("Capture full screen") { CaptureCoordinator.shared.start(.display) }
                        .buttonStyle(.glass)
                }
                .controlSize(.large)
            }
            .tint(ShnappColor.primary)
            .padding(.top, ShnappSpacing.small)
            Text("⌃⇧2 region · ⌃⇧4 window · ⌃⇧3 full screen")
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.onSurfaceMuted)
        }
        .padding(ShnappSpacing.window)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The full-colour logo when the bundle has it, otherwise the monochrome mark tinted in primary.
struct LibraryBrandMark: View {
    var body: some View {
        if let logo = ShnappBrand.logo {
            Image(nsImage: logo)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 240, maxHeight: 64)
                .accessibilityLabel("Shnapp")
        } else {
            Image(nsImage: ShnappBrand.menuBarImage)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 40, height: 40)
                .foregroundStyle(ShnappColor.primary)
                .accessibilityLabel("Shnapp")
        }
    }
}

struct LibraryLoadingState: View {
    var body: some View {
        VStack(spacing: ShnappSpacing.small) {
            ProgressView()
                .controlSize(.small)
            Text("Loading shnapps…")
                .font(ShnappFont.bodySmall)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown when a search matches nothing. Wording follows the Windows "No matching shnapps" state.
struct LibraryNoResults: View {
    let query: String
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: ShnappSpacing.medium) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 36, weight: .regular))
                .foregroundStyle(ShnappColor.onSurfaceMuted)
            Text("No matching shnapps")
                .font(ShnappFont.headlineMedium)
                .foregroundStyle(ShnappColor.onSurface)
            Text("No results for “\(query)”. Try a title, date, or capture type.")
                .font(ShnappFont.body)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("Clear search", action: onClear)
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .tint(ShnappColor.primary)
                .padding(.top, ShnappSpacing.small)
        }
        .padding(ShnappSpacing.wide)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Plain message for an empty video list.
struct LibraryEmptyMessage: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: ShnappSpacing.medium) {
            Image(systemName: icon)
                .font(.system(size: 36, weight: .regular))
                .foregroundStyle(ShnappColor.onSurfaceMuted)
            Text(title)
                .font(ShnappFont.headlineMedium)
                .foregroundStyle(ShnappColor.onSurface)
            Text(message)
                .font(ShnappFont.body)
                .foregroundStyle(ShnappColor.onSurfaceSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(ShnappSpacing.wide)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct LibraryVideosView: View {
    let library: VideoLibrary

    var body: some View {
        if library.summaries.isEmpty {
            LibraryEmptyMessage(icon: "video", title: "No recordings yet", message: "Recordings will appear here.")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(library.summaries) { summary in
                        Button {
                            Task { await VideoEditorWindowController.shared.open(id: summary.id) }
                        } label: {
                            HStack(spacing: ShnappSpacing.medium) {
                                Image(systemName: "video")
                                    .font(.system(size: 14))
                                    .foregroundStyle(ShnappColor.onSurfaceSecondary)
                                    .frame(width: 56, height: 36)
                                    .background {
                                        LibraryCheckerboard()
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: ShnappRadius.md))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: ShnappRadius.md)
                                            .strokeBorder(ShnappColor.border, lineWidth: 1)
                                    }
                                    .overlay(alignment: .bottomTrailing) {
                                        LibraryPlayBadge()
                                    }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(summary.title)
                                        .font(ShnappFont.label)
                                        .foregroundStyle(ShnappColor.onSurface)
                                        .lineLimit(1)
                                    Text("\(LibraryFormat.date(summary.createdAt)) · \(Duration.seconds(summary.duration.seconds).formatted(.time(pattern: .minuteSecond)))")
                                        .font(ShnappFont.bodySmall)
                                        .foregroundStyle(ShnappColor.onSurfaceSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, LibraryLayout.contentPadding)
                            .frame(height: LibraryListLayout.rowHeight)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .bottom) {
                            if summary.id != library.summaries.last?.id {
                                Rectangle()
                                    .fill(ShnappColor.divider)
                                    .frame(height: 1)
                            }
                        }
                    }
                }
            }
            .background(ShnappColor.surface, in: RoundedRectangle(cornerRadius: ShnappRadius.lg))
            .overlay {
                RoundedRectangle(cornerRadius: ShnappRadius.lg)
                    .strokeBorder(ShnappColor.border, lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: ShnappRadius.lg))
            .padding(.horizontal, LibraryLayout.contentPadding)
            .padding(.bottom, LibraryLayout.contentPadding)
        }
    }
}
