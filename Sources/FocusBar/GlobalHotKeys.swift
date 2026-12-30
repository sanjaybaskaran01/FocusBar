import AppKit
import Carbon

/// System-registered hotkeys, not a keyboard event tap or input monitor.
@MainActor
final class GlobalHotKeys {
    private var handler: EventHandlerRef?
    private var registrations: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void]
    private(set) var failures: [String] = []

    init(toggle: @escaping () -> Void, skip: @escaping () -> Void) {
        actions = [1: toggle, 2: skip]
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            guard status == noErr else { return status }
            let owner = Unmanaged<GlobalHotKeys>.fromOpaque(context).takeUnretainedValue()
            let id = identifier.id
            Task { @MainActor in owner.actions[id]?() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else {
            failures = ["Global shortcuts unavailable (macOS error \(result)). Use the timer menu."]
            return
        }
        register(id: 1, key: UInt32(kVK_Return), label: "Start/Pause")
        register(id: 2, key: UInt32(kVK_RightArrow), label: "Skip Rest")
    }

    private func register(id: UInt32, key: UInt32, label: String) {
        var reference: EventHotKeyRef?
        let result = RegisterEventHotKey(key, UInt32(controlKey | optionKey | cmdKey),
            EventHotKeyID(signature: 0x46425348, id: id), GetApplicationEventTarget(), 0, &reference)
        if result == noErr, let reference { registrations.append(reference) }
        else { failures.append("\(label) shortcut unavailable (macOS error \(result)).") }
    }

    deinit {
        for registration in registrations { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }
}
