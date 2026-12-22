import SwiftUI

@MainActor
@Observable
final class LibraryRenameModel: Identifiable {
    let id: UUID
    var title: String
    var errorMessage: String?
    private(set) var isSaving = false

    init(summary: ShnappSummary) {
        id = summary.id
        title = summary.title
    }

    var validationMessage: String? {
        LibraryTitle.problem(with: title)
    }

    func save(to store: LibraryStore) async -> Bool {
        guard validationMessage == nil, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            try await store.rename(id, to: title)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

struct LibraryRenameSheet: View {
    @Bindable var model: LibraryRenameModel
    let store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: ShnappSpacing.large) {
            Text("Rename shnapp")
                .font(ShnappFont.headlineSmall)
                .foregroundStyle(ShnappColor.onSurface)
            TextField("Shnapp name", text: $model.title)
                .textFieldStyle(.roundedBorder)
                .font(ShnappFont.body)
                .focused($titleFocused)
                .onSubmit { save() }
            if let message = model.errorMessage ?? model.validationMessage {
                Text(message)
                    .font(ShnappFont.bodySmall)
                    .foregroundStyle(ShnappColor.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: ShnappSpacing.small) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                Button("Rename") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.validationMessage != nil || model.isSaving)
            }
        }
        .padding(ShnappSpacing.window)
        .frame(width: 380)
        .onAppear { titleFocused = true }
    }

    private func save() {
        Task {
            if await model.save(to: store) {
                dismiss()
            }
        }
    }
}
