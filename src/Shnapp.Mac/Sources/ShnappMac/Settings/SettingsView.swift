import SwiftUI

/// The settings categories, in Windows' order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case recording
    case shortcuts
    case about
    case feedback

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .recording: "Recording"
        case .shortcuts: "Shortcuts"
        case .about: "About & Updates"
        case .feedback: "Feedback"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .recording: "record.circle"
        case .shortcuts: "keyboard"
        case .about: "info.circle"
        case .feedback: "bubble.left.and.bubble.right"
        }
    }

    var subtitle: String? {
        switch self {
        case .general, .recording: nil
        case .shortcuts: "Capture and edit without leaving the keyboard."
        case .about: "App details, installation, and update status."
        case .feedback: "Help make Shnapp better."
        }
    }
}

struct SettingsView: View {
    let model: SettingsModel
    @Bindable var navigation: SettingsNavigation

    private var selection: Binding<SettingsPane?> {
        Binding(
            get: { navigation.pane },
            set: { if let pane = $0 { navigation.pane = pane } })
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: selection) { pane in
                Label(pane.title, systemImage: pane.symbol)
                    .tag(pane)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 176, ideal: 200, max: 240)
            .safeAreaInset(edge: .bottom) {
                Text("Changes save automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(ShnappSpacing.medium)
            }
        } detail: {
            Form {
                if let message = model.errorMessage {
                    Section {
                        SettingsNotice(
                            kind: .error,
                            title: message,
                            detail: "Your captures are safe. Choose another value, or try again.")
                    }
                }
                paneContent
            }
            .formStyle(.grouped)
            .tint(ShnappColor.primary)
            .navigationTitle(navigation.pane.title)
            .navigationSubtitle(navigation.pane.subtitle ?? "")
        }
        .frame(minWidth: 640, idealWidth: SettingsWindowController.contentSize.width,
               minHeight: 480, idealHeight: SettingsWindowController.contentSize.height)
        .onAppear { model.refreshDevices() }
    }

    @ViewBuilder
    private var paneContent: some View {
        switch navigation.pane {
        case .general: GeneralSettingsPane(model: model)
        case .recording: RecordingSettingsPane(model: model)
        case .shortcuts: ShortcutsSettingsPane(model: model)
        case .about: AboutSettingsPane(model: model)
        case .feedback: FeedbackSettingsPane()
        }
    }
}

/// Inline status for a settings problem or a notice.
struct SettingsNotice: View {
    enum Kind {
        case error
        case info
        case warning
    }

    let kind: Kind
    let title: String
    var detail: String? = nil

    private var symbol: String {
        switch kind {
        case .error: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.circle.fill"
        }
    }

    private var foreground: Color {
        switch kind {
        case .error: ShnappColor.error
        case .info: ShnappColor.info
        case .warning: ShnappColor.warning
        }
    }

    private var background: Color {
        switch kind {
        case .error: ShnappColor.errorSurface
        case .info: ShnappColor.infoSurface
        case .warning: ShnappColor.warningSurface
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: ShnappSpacing.small) {
            Image(systemName: symbol)
                .font(ShnappFont.labelLarge)
                .foregroundStyle(foreground)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(ShnappFont.label)
                    .foregroundStyle(foreground)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(ShnappFont.bodySmall)
                        .foregroundStyle(ShnappColor.onSurfaceSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(ShnappSpacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: ShnappRadius.md))
    }
}
