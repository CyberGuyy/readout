// Dive Radio: a small window where Skydive speaks aloud, takes notes and makes files.
import AppKit
import Carbon.HIToolbox
import SwiftUI
import VoiceCore

// Skydive's instructions tell it to look for the purple outline, so this colour has to stay purple.
Look.accent = Color(red: 0xB1 / 255, green: 0x9D / 255, blue: 1)
Look.ink = Color(red: 0.075, green: 0.075, blue: 0.09)
Shortcut.standard = Shortcut(code: kVK_ANSI_S, mods: optionKey)

@MainActor final class App: NSObject, NSApplicationDelegate {
    let radio = Radio()
    private var item: NSStatusItem!
    private(set) var panel: RadioPanel!
    private var settings: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        Mic.restore()   // in case the last run ended mid-sentence
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "DiveRadio"
        item.button?.image = NSImage(systemSymbolName: "antenna.radiowaves.left.and.right", accessibilityDescription: "Dive Radio")
        item.button?.action = #selector(clicked); item.button?.target = self
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        panel = RadioPanel(radio: radio) { [weak self] in self?.openSettings() }
        Hotkey.shared.action = { [weak self] in self?.panel.come() }
        Hotkey.shared.register(Shortcut.current)
        panel.orderFrontRegardless()   // visible, but it doesn't take the keyboard until asked
        if ProcessInfo.processInfo.environment["RADIO_MUTED"] != nil { radio.reader.muted = true }   // for testing
        radio.reader.warmUp()
        if !UserDefaults.standard.bool(forKey: "welcomed") { UserDefaults.standard.set(true, forKey: "welcomed"); openSettings() }
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { panel.come(); return true }
    func applicationWillTerminate(_ n: Notification) { Mic.restore() }

    @objc private func clicked() {
        let e = NSApp.currentEvent
        guard e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true else { panel.isVisible ? panel.orderOut(nil) : panel.come(); return }
        let m = NSMenu()
        m.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Quit Dive Radio", action: #selector(NSApplication.terminate), keyEquivalent: "")
        item.menu = m; item.button?.performClick(nil); item.menu = nil
    }

    @objc func openSettings() {
        if settings == nil { settings = settingsWindow("Dive Radio settings", SettingsView(radio: radio)) }
        NSApp.activate(); settings?.makeKeyAndOrderFront(nil)
    }
}

#if !CHECKS
let delegate = MainActor.assumeIsolated { App() }
MainActor.assumeIsolated {
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}
#else
MainActor.assumeIsolated { runChecks() }
#endif
