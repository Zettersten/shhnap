import Foundation

@MainActor
enum RecordingHandoff {
    static func receive(_ result: RecordingResult) {
        let input = VideoRecordingInput(
            title: "Recording \(Date.now.formatted(date: .abbreviated, time: .shortened))",
            screenURL: result.screenURL,
            computerAudioURL: result.computerAudioURL,
            microphoneURL: result.microphoneURL,
            frameRate: result.options.frameRate,
            width: result.width,
            height: result.height,
            duration: result.duration)
        let root = VideoLibrary.shared.root
        Task {
            do {
                let project = try await VideoImport.createProject(root: root, from: input)
                try? FileManager.default.removeItem(at: result.directory)
                await VideoLibrary.shared.reload()
                await VideoEditorWindowController.shared.open(id: project.id)
            } catch {
                LibraryStore.shared.errorMessage = error.localizedDescription
            }
        }
    }
}
