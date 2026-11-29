import AppKit
import Carbon
import Foundation

/// Default global hotkey. Option+G, because Option+Space is ChatGPT's companion.
/// Change `defaultKeyCode` and `defaultModifiers`, then rebuild, to ship a different chord.
/// A choice saved from the menu bar overrides these until the preference is removed.
enum Hotkey {
    static let defaultKeyCode: UInt32 = UInt32(kVK_ANSI_G)
    static let defaultModifiers: UInt32 = UInt32(optionKey)
    static let signature: OSType = OSType(0x47424D69) // 'GBMi'

    static func isValid(modifiers: UInt32) -> Bool {
        let required = UInt32(controlKey) | UInt32(optionKey) | UInt32(cmdKey)
        return modifiers & required != 0
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let flags = flags.intersection(.deviceIndependentFlagsMask)
        var mods: UInt32 = 0
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        return mods
    }

    static func label(keyCode: UInt32, modifiers: UInt32) -> String {
        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 { parts.append("Control") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("Option") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("Shift") }
        if modifiers & UInt32(cmdKey) != 0 { parts.append("Command") }
        parts.append(keyName(keyCode))
        return parts.joined(separator: "+")
    }

    static func keyName(_ keyCode: UInt32) -> String {
        names[keyCode] ?? "Key \(keyCode)"
    }

    /// ANSI virtual key codes from HIToolbox/Events.h.
    private static let names: [UInt32: String] = [
        0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G",
        0x06: "Z", 0x07: "X", 0x08: "C", 0x09: "V", 0x0B: "B", 0x0C: "Q",
        0x0D: "W", 0x0E: "E", 0x0F: "R", 0x10: "Y", 0x11: "T", 0x12: "1",
        0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5", 0x18: "=",
        0x19: "9", 0x1A: "7", 0x1B: "-", 0x1C: "8", 0x1D: "0", 0x1E: "]",
        0x1F: "O", 0x20: "U", 0x21: "[", 0x22: "I", 0x23: "P", 0x24: "Return",
        0x25: "L", 0x26: "J", 0x27: "'", 0x28: "K", 0x29: ";", 0x2A: "\\",
        0x2B: ",", 0x2C: "/", 0x2D: "N", 0x2E: "M", 0x2F: ".", 0x30: "Tab",
        0x31: "Space", 0x32: "`", 0x33: "Delete",
        0x7B: "Left", 0x7C: "Right", 0x7D: "Down", 0x7E: "Up"
    ]
}

/// Set from the main actor. Read from the Carbon callback after it hops back.
nonisolated(unsafe) var hotkeyFire: (@MainActor () -> Void)?

/// Top-level so it can be an EventHandlerUPP. The SDK imports this callback as
/// (EventHandlerCallRef?, EventRef?, UnsafeMutableRawPointer?) -> OSStatus.
/// Carbon delivers it on the main thread; the job hops to the main actor.
private func carbonHotKeyHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    MainJob {
        hotkeyFire?()
    }.run()
    return noErr
}

@MainActor
final class HotkeyController {
    static let shared = HotkeyController()

    // Carbon opaque pointers are not Sendable. They are only touched on the main actor.
    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var handlerRef: EventHandlerRef?
    private var installed = false
    private var currentCode: UInt32 = Hotkey.defaultKeyCode
    private var currentMods: UInt32 = Hotkey.defaultModifiers

    private init() {}

    func start(onPressed: @escaping @MainActor () -> Void) {
        hotkeyFire = onPressed
        currentCode = Prefs.keyCode
        currentMods = Prefs.modifiers
        if !register(keyCode: currentCode, modifiers: currentMods) {
            currentCode = Hotkey.defaultKeyCode
            currentMods = Hotkey.defaultModifiers
            if register(keyCode: currentCode, modifiers: currentMods) {
                Prefs.keyCode = currentCode
                Prefs.modifiers = currentMods
            } else {
                PanelController.shared.showNotice("Hotkey is already in use. Pick another from the menu.")
            }
        }
    }

    func replace(keyCode: UInt32, modifiers: UInt32) -> Bool {
        guard Hotkey.isValid(modifiers: modifiers) else { return false }
        let oldCode = currentCode
        let oldMods = currentMods
        unregisterHotKeyOnly()
        if register(keyCode: keyCode, modifiers: modifiers) {
            currentCode = keyCode
            currentMods = modifiers
            Prefs.keyCode = keyCode
            Prefs.modifiers = modifiers
            return true
        }
        _ = register(keyCode: oldCode, modifiers: oldMods)
        currentCode = oldCode
        currentMods = oldMods
        return false
    }

    func unregister() {
        unregisterHotKeyOnly()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
            installed = false
        }
    }

    private func unregisterHotKeyOnly() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    @discardableResult
    private func register(keyCode: UInt32, modifiers: UInt32) -> Bool {
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Hotkey.signature, id: 1)
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr else { return false }
        hotKeyRef = ref
        return true
    }

    private func installHandlerIfNeeded() {
        guard !installed else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var ref: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            carbonHotKeyHandler,
            1,
            &spec,
            nil,
            &ref
        )
        if status == noErr {
            installed = true
            handlerRef = ref
        }
    }
}
