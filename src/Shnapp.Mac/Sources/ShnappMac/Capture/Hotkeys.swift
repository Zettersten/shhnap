import AppKit
import Carbon

/// Global shortcuts that work while Shnapp is in the background, matching the Windows app's Ctrl+Shift+2/3/4.
@MainActor
enum HotKeys {
    private static var installed = false
    private static var references: [EventHotKeyRef?] = []
    private static var escapeReference: EventHotKeyRef?

    static func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, nil)

        let modifiers = UInt32(controlKey) | UInt32(shiftKey)
        register(keyCode: UInt32(kVK_ANSI_2), modifiers: modifiers, id: 1)
        register(keyCode: UInt32(kVK_ANSI_3), modifiers: modifiers, id: 2)
        register(keyCode: UInt32(kVK_ANSI_4), modifiers: modifiers, id: 3)

        let videoModifiers = UInt32(optionKey) | UInt32(shiftKey)
        register(keyCode: UInt32(kVK_ANSI_2), modifiers: videoModifiers, id: 4)
        register(keyCode: UInt32(kVK_ANSI_3), modifiers: videoModifiers, id: 5)
        register(keyCode: UInt32(kVK_ANSI_4), modifiers: videoModifiers, id: 6)

        register(keyCode: UInt32(kVK_ANSI_5), modifiers: modifiers, id: 8)
    }

    static func shortcut(for mode: CaptureMode) -> String {
        switch mode {
        case .region: "⌃⇧2"
        case .display: "⌃⇧3"
        case .window: "⌃⇧4"
        }
    }

    static func videoShortcut(for mode: CaptureMode) -> String {
        switch mode {
        case .region: "⌥⇧2"
        case .display: "⌥⇧3"
        case .window: "⌥⇧4"
        }
    }

    /// Esc cancels a recording. It is registered only while one is running, so it is not taken otherwise.
    static func registerEscape() {
        guard escapeReference == nil else { return }
        RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: fourCharacterCode("SHNP"), id: 7),
                            GetApplicationEventTarget(), 0, &escapeReference)
    }

    static func unregisterEscape() {
        guard let reference = escapeReference else { return }
        UnregisterEventHotKey(reference)
        escapeReference = nil
    }

    fileprivate static func handle(_ id: UInt32) {
        switch id {
        case 1: CaptureCoordinator.shared.start(.region)
        case 2: CaptureCoordinator.shared.start(.display)
        case 3: CaptureCoordinator.shared.start(.window)
        case 4: RecordingCoordinator.shared.start(.region)
        case 5: RecordingCoordinator.shared.start(.display)
        case 6: RecordingCoordinator.shared.start(.window)
        case 7: RecordingCoordinator.shared.cancel()
        case 8: CameraCapture.shared.start()
        default: break
        }
    }

    private static func register(keyCode: UInt32, modifiers: UInt32, id: UInt32) {
        var reference: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: fourCharacterCode("SHNP"), id: id)
        RegisterEventHotKey(keyCode, modifiers, identifier, GetApplicationEventTarget(), 0, &reference)
        references.append(reference)
    }

    private static func fourCharacterCode(_ text: String) -> OSType {
        text.utf8.reduce(0) { ($0 << 8) + OSType($1) }
    }
}

private let hotKeyHandler: EventHandlerUPP = { _, event, _ in
    var identifier = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                   EventParamType(typeEventHotKeyID), nil,
                                   MemoryLayout<EventHotKeyID>.size, nil, &identifier)
    guard status == noErr else { return status }
    let id = identifier.id
    DispatchQueue.main.async {
        MainActor.assumeIsolated {
            HotKeys.handle(id)
        }
    }
    return noErr
}
