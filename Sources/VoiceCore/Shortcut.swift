// The one global shortcut each app has, and the button that changes it.
import AppKit
import Carbon.HIToolbox
import SwiftUI

package struct Shortcut: Equatable {
    package var code: Int, mods: Int
    package init(code: Int, mods: Int) { self.code = code; self.mods = mods }
    /// Each app sets its own before anything else runs.
    package static var standard = Shortcut(code: kVK_ANSI_R, mods: optionKey)
    package static var current: Shortcut {
        get {
            let d = UserDefaults.standard
            return d.object(forKey: "hotkeyCode") == nil ? standard : Shortcut(code: d.integer(forKey: "hotkeyCode"), mods: d.integer(forKey: "hotkeyMods"))
        }
        set { UserDefaults.standard.set(newValue.code, forKey: "hotkeyCode"); UserDefaults.standard.set(newValue.mods, forKey: "hotkeyMods") }
    }
    package var label: String {
        var s = ""
        if mods & controlKey != 0 { s += "⌃" }; if mods & optionKey != 0 { s += "⌥" }
        if mods & shiftKey != 0 { s += "⇧" }; if mods & cmdKey != 0 { s += "⌘" }
        return s + Self.name(code)
    }
    /// Spelled out for instructions: "Option + S".
    package var spoken: String {
        [(controlKey, "Control"), (optionKey, "Option"), (shiftKey, "Shift"), (cmdKey, "Command")].filter { mods & $0.0 != 0 }.map(\.1).joined(separator: " + ") + " + " + Self.name(code)
    }
    static func name(_ code: Int) -> String {
        let special = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
        if let s = special[code] { return s }
        // Always name keys by their Latin letter, even while a Russian layout is active.
        guard let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return "key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var dead: UInt32 = 0, len = 0, chars = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes { raw in
            _ = UCKeyTranslate(raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                               UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
        }
        return String(utf16CodeUnits: chars, count: len).uppercased()
    }
}

package final class Hotkey {
    package static let shared = Hotkey()
    package var action: () -> Void = {}
    private var ref: EventHotKeyRef?
    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { Hotkey.shared.action() }
            return noErr
        }, 1, &spec, nil, nil)
    }
    @discardableResult package func register(_ s: Shortcut) -> Bool {
        unregister()
        return RegisterEventHotKey(UInt32(s.code), UInt32(s.mods), EventHotKeyID(signature: 0x4456_5244, id: 1), GetApplicationEventTarget(), 0, &ref) == noErr
    }
    package func unregister() { if let ref { UnregisterEventHotKey(ref) }; ref = nil }
}

package struct ShortcutButton: View {
    private let changed: () -> Void
    package init(changed: @escaping () -> Void = {}) { self.changed = changed }
    @State private var shortcut = Shortcut.current
    @State private var recording = false
    @State private var monitor: Any?
    package var body: some View {
        PlainButton(recording ? "Press the new keys" : shortcut.label, on: recording) { recording ? stop() : record() }
            .onDisappear { if recording { stop() } }
    }
    private func record() {
        recording = true; Hotkey.shared.unregister()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if Int(e.keyCode) == kVK_Escape { stop(); return nil }
            var m = 0
            if e.modifierFlags.contains(.control) { m |= controlKey }
            if e.modifierFlags.contains(.option) { m |= optionKey }
            if e.modifierFlags.contains(.command) { m |= cmdKey }
            guard m != 0 else { NSSound.beep(); return nil }   // a bare letter would hijack normal typing
            if e.modifierFlags.contains(.shift) { m |= shiftKey }
            let new = Shortcut(code: Int(e.keyCode), mods: m)
            if Hotkey.shared.register(new) { Shortcut.current = new; shortcut = new; changed() } else { NSSound.beep() }
            stop(); return nil
        }
    }
    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil; Hotkey.shared.register(Shortcut.current)
    }
}
