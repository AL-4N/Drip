import Carbon.HIToolbox
import ServiceManagement

/// ⌃⌥⌘D from anywhere. macOS delivers only this one combination, so no other typing is seen.
final class Shortcut {
    static let name = "⌃⌥⌘D"
    private var key: EventHotKeyRef?, handler: EventHandlerRef?
    private let action: () -> Void

    init(_ action: @escaping () -> Void) { self.action = action }

    var isOn: Bool {
        get { key != nil }
        set {
            guard newValue != isOn else { return }
            if !newValue { UnregisterEventHotKey(key); key = nil; return }
            if handler == nil {
                var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
                InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
                    Unmanaged<Shortcut>.fromOpaque(me!).takeUnretainedValue().action()
                    return noErr
                }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
            }
            let id = EventHotKeyID(signature: 0x44524950, id: 1)
            let status = RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(controlKey | optionKey | cmdKey), id, GetApplicationEventTarget(), 0, &key)
            if status != noErr { log.error("shortcut unavailable: \(status)") }
        }
    }
}

enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) {
        do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
        catch { log.error("login item: \(String(describing: error), privacy: .public)") }
    }
}
