import AppKit
import Carbon

protocol HotkeyManagerDelegate: AnyObject { func hotkeyTriggered() }

final class HotkeyManager {
    static let shared = HotkeyManager(); private init() { installHandler() }
    weak var delegate: HotkeyManagerDelegate?
    private var hotKeyRef: EventHotKeyRef?
    // Fixed: Avoid failable OSType initializer by using a deterministic four-char code builder.
    private let hotKeySignature: OSType = "OPHK".fourCharCodeValue
    private var hotKeyID = EventHotKeyID()
    private(set) var lastRegisteredShortcut: String? = nil
    private var keyMonitor: Any?
    private var fallbackSpec: (keyCode: UInt32, needCmd: Bool, needShift: Bool, needOpt: Bool, needCtrl: Bool)?

    func register(hotkey: String) {
        unregister()
        let parsed = parse(hotkey: hotkey)
        guard let keyCode = parsed.keyCode else { return }
    hotKeyID = EventHotKeyID(signature: hotKeySignature, id: 1)
        let status = RegisterEventHotKey(keyCode, parsed.modifiers, hotKeyID, GetEventDispatcherTarget(), 0, &hotKeyRef)
        if status != noErr {
            print("[Hotkey] Registration failed (status=\(status)) for: \(hotkey)")
            // Install fallback monitor.
            installFallbackMonitor(keyCode: keyCode, modifiers: parsed.modifiers, original: hotkey)
        } else {
            lastRegisteredShortcut = hotkey
            print("[Hotkey] Registered: \(hotkey) (keyCode=\(keyCode), modifiers=\(parsed.modifiers))")
            removeFallbackMonitor()
        }
    }
    func unregister() { if let hk = hotKeyRef { UnregisterEventHotKey(hk); hotKeyRef = nil } }

    @discardableResult
    func validateAndRegister(_ shortcut: String) -> Bool {
        register(hotkey: shortcut) // reuse existing logic; parse() returns nil if invalid
        let parsed = parse(hotkey: shortcut)
        return parsed.keyCode != nil
    }

    private func parse(hotkey: String) -> (keyCode: UInt32?, modifiers: UInt32) {
        var normalized = hotkey.lowercased()
            .replacingOccurrences(of: "⌘", with: "cmd+")
            .replacingOccurrences(of: "⇧", with: "shift+")
            .replacingOccurrences(of: "⌥", with: "option+")
            .replacingOccurrences(of: "⌃", with: "ctrl+")
        if normalized.hasSuffix("+") { normalized.removeLast() }
        let parts = normalized.split(separator: "+").map(String.init)
        var mods: UInt32 = 0; var keyCode: UInt32?
        for p in parts {
            switch p {
            case "cmd", "command": mods |= UInt32(cmdKey)
            case "shift": mods |= UInt32(shiftKey)
            case "alt", "option": mods |= UInt32(optionKey)
            case "ctrl", "control": mods |= UInt32(controlKey)
            default: keyCode = Self.keyCodeMap[p]
            }
        }
    if keyCode == nil { print("[Hotkey] Parse failed: no valid keyCode for: \(hotkey) (normalized=\(normalized))") }
        else { print("[Hotkey] Parse -> keyCode=\(keyCode!), mods=\(mods) for: \(hotkey)") }
        return (keyCode, mods)
    }
    private static let keyCodeMap: [String: UInt32] = [
        "a": UInt32(kVK_ANSI_A), "b": UInt32(kVK_ANSI_B), "c": UInt32(kVK_ANSI_C), "d": UInt32(kVK_ANSI_D),
        "e": UInt32(kVK_ANSI_E), "f": UInt32(kVK_ANSI_F), "g": UInt32(kVK_ANSI_G), "h": UInt32(kVK_ANSI_H),
        "i": UInt32(kVK_ANSI_I), "j": UInt32(kVK_ANSI_J), "k": UInt32(kVK_ANSI_K), "l": UInt32(kVK_ANSI_L),
        "m": UInt32(kVK_ANSI_M), "n": UInt32(kVK_ANSI_N), "o": UInt32(kVK_ANSI_O), "p": UInt32(kVK_ANSI_P),
        "q": UInt32(kVK_ANSI_Q), "r": UInt32(kVK_ANSI_R), "s": UInt32(kVK_ANSI_S), "t": UInt32(kVK_ANSI_T),
        "u": UInt32(kVK_ANSI_U), "v": UInt32(kVK_ANSI_V), "w": UInt32(kVK_ANSI_W), "x": UInt32(kVK_ANSI_X),
        "y": UInt32(kVK_ANSI_Y), "z": UInt32(kVK_ANSI_Z),
        "space": UInt32(kVK_Space), "return": UInt32(kVK_Return), "enter": UInt32(kVK_Return), "tab": UInt32(kVK_Tab)
    ]

    private func installHandler() {
        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var hkID = EventHotKeyID();
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            if status == noErr, hkID.signature == HotkeyManager.shared.hotKeySignature {
                print("[Hotkey] Carbon handler fired (id=\(hkID.id))")
                HotkeyManager.shared.delegate?.hotkeyTriggered()
            }
            return noErr
        }, 1, &eventSpec, nil, nil)
    }

    // MARK: - Fallback monitor
    private func installFallbackMonitor(keyCode: UInt32, modifiers: UInt32, original: String) {
        removeFallbackMonitor()
        let needCmd = (modifiers & UInt32(cmdKey)) != 0
        let needShift = (modifiers & UInt32(shiftKey)) != 0
        let needOpt = (modifiers & UInt32(optionKey)) != 0
        let needCtrl = (modifiers & UInt32(controlKey)) != 0
        fallbackSpec = (keyCode, needCmd, needShift, needOpt, needCtrl)
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { ev in
            guard let spec = self.fallbackSpec else { return }
            if UInt32(ev.keyCode) == spec.keyCode &&
                (!spec.needCmd || ev.modifierFlags.contains(.command)) &&
                (!spec.needShift || ev.modifierFlags.contains(.shift)) &&
                (!spec.needOpt || ev.modifierFlags.contains(.option)) &&
                (!spec.needCtrl || ev.modifierFlags.contains(.control)) {
                print("[Hotkey][Fallback] Detected shortcut: \(original)")
                self.delegate?.hotkeyTriggered()
            }
        }
        print("[Hotkey] Using fallback global monitor for: \(original)")
    }

    private func removeFallbackMonitor() {
        if let mon = keyMonitor { NSEvent.removeMonitor(mon); keyMonitor = nil; fallbackSpec = nil }
    }
}

// MARK: - Helpers
private extension String {
    /// Convert a 1-4 character ASCII string into an OSType (FourCharCode). Excess characters are ignored.
    var fourCharCodeValue: OSType {
        var result: OSType = 0
        for scalar in unicodeScalars.prefix(4) { result = (result << 8) + OSType(scalar.value) }
        return result
    }
}
