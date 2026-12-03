import AppKit
import Carbon

struct CaptureShortcut: Equatable {
    let keyCode: UInt16
    let modifiers: NSEvent.ModifierFlags

    private static let functionKeys: [UInt16] = [
        UInt16(kVK_F1), UInt16(kVK_F2), UInt16(kVK_F3), UInt16(kVK_F4), UInt16(kVK_F5),
        UInt16(kVK_F6), UInt16(kVK_F7), UInt16(kVK_F8), UInt16(kVK_F9), UInt16(kVK_F10),
        UInt16(kVK_F11), UInt16(kVK_F12), UInt16(kVK_F13), UInt16(kVK_F14), UInt16(kVK_F15),
        UInt16(kVK_F16), UInt16(kVK_F17), UInt16(kVK_F18), UInt16(kVK_F19), UInt16(kVK_F20)
    ]
    fileprivate static let supportedModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    static let defaultShortcut = CaptureShortcut(code: kVK_F1, modifiers: [])!

    init?(code: Int, modifiers: NSEvent.ModifierFlags) {
        guard (0...127).contains(code), modifiers.isSubset(of: Self.supportedModifiers) else { return nil }
        let key = UInt16(code)
        // Keep simple typing and the common single-Command editing shortcuts available to other apps.
        guard Self.functionKeys.contains(key) || !modifiers.intersection([.control, .option]).isEmpty
                || modifiers.contains([.command, .shift]) else { return nil }
        keyCode = key
        self.modifiers = modifiers
    }

    init?(event: NSEvent) {
        self.init(code: Int(event.keyCode), modifiers: event.modifierFlags.intersection(Self.supportedModifiers))
    }

    var title: String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let prefix = symbols.compactMap { modifiers.contains($0.0) ? $0.1 : nil }.joined()
        return prefix + keyTitle
    }

    private var keyTitle: String {
        if let function = Self.functionKeys.firstIndex(of: keyCode) { return "F\(function + 1)" }
        switch Int(keyCode) {
        case kVK_Return: return "↩"
        case kVK_ANSI_KeypadEnter: return "⌤"
        case kVK_Space: return String(localized: "空格")
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "⎋"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        default: return translatedKeyTitle() ?? String(localized: "按键 \(keyCode)")
        }
    }

    private func translatedKeyTitle() -> String? {
        guard let input = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData),
              let bytes = CFDataGetBytePtr(Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()) else { return nil }
        var state: UInt32 = 0
        var length = 0
        var units = [UniChar](repeating: 0, count: 8)
        let status = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) {
            UCKeyTranslate($0, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysMask), &state, units.count, &length, &units)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(decoding: units.prefix(length), as: UTF16.self).uppercased()
    }

    fileprivate var carbonModifiers: UInt32 {
        let values: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        return values.reduce(0) { $0 | (modifiers.contains($1.0) ? UInt32($1.1) : 0) }
    }
}

@MainActor
final class HotkeyManager {
    private static let signature: OSType = 0x53494D50 // 'SIMP'

    private var handler: EventHandlerRef?
    private var hotkey: EventHotKeyRef?
    private var activeID: UInt32 = 0
    private(set) var shortcut: CaptureShortcut?
    private var onPress: (() -> Void)?

    /// Reserves the candidate before releasing the old shortcut so a conflict leaves it active.
    func register(_ candidate: CaptureShortcut, onPress: @escaping () -> Void) -> OSStatus {
        if candidate == shortcut {
            self.onPress = onPress
            return noErr
        }

        if handler == nil {
            let status = installHandler()
            guard status == noErr else { return status }
        }
        let candidateID = activeID &+ 1
        let identifier = EventHotKeyID(signature: Self.signature, id: candidateID)
        var newHotkey: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(candidate.keyCode), candidate.carbonModifiers, identifier,
                                        GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &newHotkey)
        guard status == noErr else { return status }
        if let hotkey {
            let releaseStatus = UnregisterEventHotKey(hotkey)
            if releaseStatus != noErr {
                if let newHotkey { UnregisterEventHotKey(newHotkey) }
                return releaseStatus
            }
        }
        hotkey = newHotkey
        activeID = candidateID
        shortcut = candidate
        self.onPress = onPress
        return noErr
    }

    private func installHandler() -> OSStatus {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        return InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var received = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &received)
            guard status == noErr else { return OSStatus(eventNotHandledErr) }

            // Carbon dispatches this handler on the application event loop.
            return MainActor.assumeIsolated {
                let manager = Unmanaged<HotkeyManager>.fromOpaque(context).takeUnretainedValue()
                guard received.signature == HotkeyManager.signature, received.id == manager.activeID else {
                    return OSStatus(eventNotHandledErr)
                }
                manager.onPress?()
                return noErr
            }
        }, 1, &eventType, context, &handler)
    }

    static func failureMessage(_ status: OSStatus) -> String {
        if status == eventHotKeyExistsErr {
            return String(localized: "此快捷键已被占用，请尝试其他组合。")
        }
        return String(localized: "系统无法注册此快捷键（\(status)）。")
    }

    func unregister() {
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let handler { RemoveEventHandler(handler) }
        hotkey = nil
        handler = nil
        shortcut = nil
        onPress = nil
    }
}
