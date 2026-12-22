import AppKit
import SwiftUI

struct GeneralSettingsPane: View {
    let model: SettingsModel

    private var startOnLogin: Binding<Bool> {
        Binding(
            get: { model.settings.startOnLogin },
            set: { model.setStartOnLogin($0) })
    }

    var body: some View {
        SettingsSection(title: "Capture") {
            SettingsToggleRow(
                title: "Start Shnapp at sign-in",
                detail: "Open Shnapp in the menu bar when you log in.",
                isOn: startOnLogin)
            if let notice = model.loginItemNotice {
                SettingsNotice(kind: .info, title: notice)
                Button("Open Login Items") {
                    LoginItem.openSystemSettings()
                }
                .buttonStyle(.bordered)
            }
            SettingsToggleRow(
                title: "Copy new shnapps automatically",
                detail: "Your latest capture is ready to paste.",
                isOn: model.binding(\.autoCopy))
            SettingsToggleRow(
                title: "Soft shadow on window shnapps",
                detail: "Add a shadow around window captures by default.",
                isOn: model.binding(\.windowShadow))
        }

        SettingsSection(title: "Appearance") {
            SettingsPickerRow(title: "Theme", isSegmented: true, selection: model.binding(\.theme)) {
                Text("System").tag(ShnappTheme.system)
                Text("Light").tag(ShnappTheme.light)
                Text("Dark").tag(ShnappTheme.dark)
            }
        }

        SettingsSection(title: "Local library", footer: "Shnapps, videos and settings are saved in this folder.") {
            LabeledContent {
                Button("Show in Finder") {
                    try? FileManager.default.createDirectory(at: model.root, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(model.root)
                }
                .buttonStyle(.bordered)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Location")
                    Text(model.root.path(percentEncoded: false))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

struct RecordingSettingsPane: View {
    let model: SettingsModel

    private var frameRate: Binding<Int> {
        Binding(
            get: { model.settings.videoFrameRate ?? 0 },
            set: { rate in model.update { $0.videoFrameRate = rate == 0 ? nil : rate } })
    }

    private var cameraFooter: String {
        model.cameras.isEmpty
            ? "No camera is connected. Automatic uses one when it is available."
            : "Automatic uses the system's default camera."
    }

    private var microphoneFooter: String? {
        model.settings.videoCaptureMicrophone ? nil : "Turn on Record microphone to use this source."
    }

    var body: some View {
        SettingsSection(title: "Audio", footer: microphoneFooter) {
            SettingsToggleRow(
                title: "Record computer audio",
                detail: "Include sound playing through your default output device.",
                isOn: model.binding(\.videoCaptureSystemAudio))
            SettingsToggleRow(
                title: "Record microphone",
                detail: "Keep your voice on a separate editable track.",
                isOn: model.binding(\.videoCaptureMicrophone))
            SettingsPickerRow(title: "Microphone source", selection: model.deviceBinding(\.videoMicrophoneSourceId)) {
                Text("System default").tag("")
                ForEach(model.microphones) { Text($0.name).tag($0.id) }
                if let missing = model.missingMicrophoneID {
                    Text("Saved microphone (not connected)").tag(missing)
                }
            }
            .disabled(!model.settings.videoCaptureMicrophone)
        }

        SettingsSection(title: "Camera", footer: cameraFooter) {
            SettingsToggleRow(
                title: "Record camera video",
                detail: "Not available yet. Recordings capture the screen and audio only.",
                isOn: .constant(false))
            .disabled(true)
            SettingsPickerRow(title: "Camera source for photos and recordings", selection: model.deviceBinding(\.cameraSourceId)) {
                Text("Automatic").tag("")
                ForEach(model.cameras) { Text($0.name).tag($0.id) }
                if let missing = model.missingCameraID {
                    Text("Saved camera (not connected)").tag(missing)
                }
            }
            LabeledContent {
                Button("Take camera photo") {
                    CameraCapture.shared.start()
                }
                .buttonStyle(.bordered)
            } label: {
                SettingsLabel(title: "Take a camera photo", detail: "Return takes the photo, Esc cancels.")
            }
        }

        SettingsSection(title: "Screen") {
            SettingsToggleRow(
                title: "Show pointer",
                detail: "Include the mouse pointer in video recordings.",
                isOn: model.binding(\.videoCaptureCursor))
            SettingsPickerRow(title: "Frame rate", isSegmented: true, selection: frameRate) {
                Text("Automatic").tag(0)
                Text("30 fps").tag(30)
                Text("60 fps").tag(60)
                Text("120 fps").tag(120)
            }
        }
    }
}

struct ShortcutsSettingsPane: View {
    let model: SettingsModel

    var body: some View {
        SettingsSection(title: "Screenshot capture") {
            ShortcutRow(title: "Take a camera photo", keys: "⌃⇧5")
            ShortcutRow(title: "Capture a window", keys: "⌃⇧4")
            ShortcutRow(title: "Capture the display under the pointer", keys: "⌃⇧3")
            ShortcutRow(title: "Capture a region", keys: "⌃⇧2")
        }

        SettingsSection(title: "Video capture") {
            ShortcutRow(title: "Record a window", keys: "⌥⇧4")
            ShortcutRow(title: "Record the display under the pointer", keys: "⌥⇧3")
            ShortcutRow(title: "Record a rectangular region", keys: "⌥⇧2")
            ShortcutRow(title: "Cancel a recording", keys: "Esc")
        }

        SettingsSection(title: "Print Screen") {
            SettingsNotice(
                kind: .warning,
                title: "Not available on macOS",
                detail: "Apple keyboards have no Print Screen key, and macOS does not pass that key to apps without extra permissions. Your choice is saved for when it is supported.")
            SettingsToggleRow(
                title: "Use Print Screen",
                detail: "Capture with the plain Print Screen key while Shnapp is running.",
                isOn: model.binding(\.printScreenEnabled))
            SettingsPickerRow(title: "Print Screen capture mode", isSegmented: true, selection: model.binding(\.printScreenMode)) {
                Text("Full screen").tag(PrintScreenMode.fullScreen)
                Text("Window").tag(PrintScreenMode.window)
                Text("Region").tag(PrintScreenMode.region)
            }
            .disabled(!model.settings.printScreenEnabled)
        }

        SettingsSection(title: "Navigation and image editing") {
            ShortcutRow(title: "Back / forward in the Library", keys: "⌘[ / ⌘]")
            ShortcutRow(title: "Focus Library search", keys: "⌘F")
            ShortcutRow(title: "Recent shnapps on canvas", keys: "⌃⇧G")
            ShortcutRow(title: "Select all", keys: "⌘A")
            ShortcutRow(title: "Undo / redo", keys: "⌘Z / ⇧⌘Z")
            ShortcutRow(title: "Copy image / export PNG", keys: "⌘C / ⌘E")
            ShortcutRow(title: "Duplicate / delete element", keys: "⌘D / Delete")
            ShortcutRow(title: "Move element to front / back", keys: "⌃] / ⌃[")
            ShortcutRow(title: "Nudge selected element, 1 / 10 px", keys: "Arrows / ⇧Arrows")
            ShortcutRow(title: "Bold / italic / underline text", keys: "⌘B / ⌘I / ⌘U")
            ShortcutRow(title: "Finish editing text", keys: "⌃↩ / Esc")
        }

        SettingsSection(title: "Video editing") {
            ShortcutRow(title: "Play or pause", keys: "Space")
            ShortcutRow(title: "Reverse / pause / forward", keys: "J / K / L")
            ShortcutRow(title: "Step playhead 1 frame, or 5 with ⇧", keys: "← / →")
            ShortcutRow(title: "Seek to start / end", keys: "Home / End")
            ShortcutRow(title: "Mark range start / end", keys: "I / O")
            ShortcutRow(title: "Split at playhead", keys: "⌘K")
            ShortcutRow(title: "Add transition at cut", keys: "⌘D")
            ShortcutRow(title: "Add text / paste image / export", keys: "⌘T / ⌘V / ⌘M")
            ShortcutRow(title: "Delete clip / close gap", keys: "Delete / ⇧Delete")
            ShortcutRow(title: "Toggle snapping", keys: "S")
            ShortcutRow(title: "Zoom timeline", keys: "+ / -")
            ShortcutRow(title: "Clear selection", keys: "Esc")
        }
    }
}

struct AboutSettingsPane: View {
    let model: SettingsModel

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    var body: some View {
        Section {
            HStack(alignment: .center, spacing: ShnappSpacing.large) {
                logo
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shnapp")
                        .font(.title2.weight(.semibold))
                    Text("Version \(version)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text("Capture first. Think less.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, ShnappSpacing.small)
        }

        SettingsSection(title: "Updates", footer: "Updates are delivered through GitHub releases. Automatic updates are not wired up on macOS yet.") {
            Link("View the latest release on GitHub", destination: SettingsLinks.releases)
        }

        SettingsSection(title: "Links") {
            Link("Visit shhnap.com", destination: SettingsLinks.website)
            Link("Open source repository", destination: SettingsLinks.repository)
            Link("Send feedback", destination: SettingsLinks.issues)
            Link("About the creator", destination: SettingsLinks.creator)
            Link("Privacy", destination: SettingsLinks.privacy)
        }

        Section {
            Text("Published by Nenvy LLC · Created by Erik Zettersten · MIT licensed")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var logo: some View {
        if let image = ShnappBrand.logo {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: 120)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(ShnappColor.primary)
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
        }
    }
}

struct FeedbackSettingsPane: View {
    var body: some View {
        SettingsSection(title: "Share an idea or issue", footer: "GitHub issues keep bug reports and feature ideas in one place.") {
            Link("Report a bug", destination: SettingsLinks.bugReport)
            Link("Request a feature", destination: SettingsLinks.featureRequest)
            Link("Browse existing issues", destination: SettingsLinks.issues)
        }

        SettingsSection(title: "Before you send") {
            Text("Include your Shnapp version and macOS version when reporting a bug. Avoid sharing private captures.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
