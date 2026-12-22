import SwiftUI

/// A titled group of rows in a grouped Form. Labels sit on the left and controls on the right.
struct SettingsSection<Content: View>: View {
    let title: String
    var footer: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        Section {
            content
        } header: {
            Text(title)
        } footer: {
            if let footer {
                Text(footer)
            }
        }
    }
}

struct SettingsLabel: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SettingsToggleRow: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingsLabel(title: title, detail: detail)
        }
        .toggleStyle(.switch)
    }
}

/// A label on the left and a picker on the right. Short choices use the segmented style; long lists use a menu.
struct SettingsPickerRow<Selection: Hashable, Options: View>: View {
    let title: String
    var detail: String? = nil
    var isSegmented = false
    @Binding var selection: Selection
    @ViewBuilder let options: Options

    var body: some View {
        LabeledContent {
            if isSegmented {
                Picker(title, selection: $selection) {
                    options
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } else {
                Picker(title, selection: $selection) {
                    options
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
        } label: {
            SettingsLabel(title: title, detail: detail)
        }
    }
}

struct ShortcutRow: View {
    let title: String
    let keys: String

    var body: some View {
        LabeledContent {
            ShortcutPill(keys: keys)
        } label: {
            Text(title)
        }
    }
}

/// A keyboard combination in monospaced type, as shown in the Shortcuts reference.
struct ShortcutPill: View {
    let keys: String

    var body: some View {
        Text(keys)
            .font(ShnappFont.mono)
            .foregroundStyle(ShnappColor.onSurface)
            .padding(.horizontal, ShnappSpacing.small)
            .padding(.vertical, 3)
            .fixedSize()
            .shnappGlass(in: Capsule(), fallback: ShnappColor.surfaceMuted)
    }
}

enum SettingsLinks {
    static let website = URL(string: "https://shhnap.com/")!
    static let privacy = URL(string: "https://shhnap.com/privacy/")!
    static let repository = URL(string: "https://github.com/Zettersten/shhnap")!
    static let releases = URL(string: "https://github.com/Zettersten/shhnap/releases/latest")!
    static let issues = URL(string: "https://github.com/Zettersten/shhnap/issues")!
    static let bugReport = URL(string: "https://github.com/Zettersten/shhnap/issues/new?template=01-bug.yml")!
    static let featureRequest = URL(string: "https://github.com/Zettersten/shhnap/issues/new?template=02-feature-request.yml")!
    static let creator = URL(string: "https://zettersten.com/")!
}
