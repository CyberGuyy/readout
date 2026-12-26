// The floating player and the settings window.
import Carbon.HIToolbox
import Combine
import ServiceManagement
import SwiftUI

let lavender = Color(red: 0xB1 / 255, green: 0x9D / 255, blue: 0xFF / 255)
let ink = Color(red: 0.075, green: 0.075, blue: 0.09)

struct IconButton: View {
    let symbol: String, label: String
    var size: CGFloat = 13
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .frame(width: 28, height: 28).contentShape(Rectangle())
                .background(Circle().fill(.white.opacity(over ? 0.1 : 0)))
        }
        .buttonStyle(.plain).foregroundStyle(.white.opacity(over ? 1 : 0.75))
        .onHover { over = $0 }.help(label).accessibilityLabel(label)
    }
}

struct SpeedStepper: View {
    @ObservedObject var reader: Reader
    var body: some View {
        HStack(spacing: 0) {
            IconButton(symbol: "minus", label: "Slower", size: 11) { reader.nudge(-0.1) }
            Text(String(format: "%.1f×", reader.speed)).font(.system(size: 12, weight: .semibold)).monospacedDigit().frame(width: 36)
            IconButton(symbol: "plus", label: "Faster", size: 11) { reader.nudge(0.1) }
        }
    }
}

// MARK: - Player

struct PlayerView: View {
    @ObservedObject var reader: Reader
    let settings: () -> Void

    private var text: String {
        switch reader.state {
        case .looking: "Looking at your screen…"
        case .message(let m): m
        default: reader.line
        }
    }
    private var hasAudio: Bool { !reader.clips.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text(text).font(.system(size: 13)).lineSpacing(2).lineLimit(3).foregroundStyle(.white.opacity(0.95))
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                IconButton(symbol: "xmark", label: "Stop and close", size: 11) { reader.close() }.padding(.top, -6).padding(.trailing, -6)
            }
            if let n = reader.notice { Text(n).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            if hasAudio {
                HStack(spacing: 4) {
                    IconButton(symbol: "backward.fill", label: "Back") { reader.skip(-1) }
                    Button { reader.toggle() } label: {
                        Image(systemName: reader.state == .playing ? "pause.fill" : reader.state == .finished ? "arrow.counterclockwise" : "play.fill")
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(ink).frame(width: 34, height: 34)
                            .background(Circle().fill(lavender)).contentShape(Circle())
                    }.buttonStyle(.plain).accessibilityLabel(reader.state == .playing ? "Pause" : "Play")
                    IconButton(symbol: "forward.fill", label: "Skip") { reader.skip(1) }
                    Spacer()
                    SpeedStepper(reader: reader)
                    IconButton(symbol: "gearshape.fill", label: "Settings") { settings() }.padding(.trailing, -6)
                }
                GeometryReader { g in
                    let done = reader.state == .finished ? 1 : Double(reader.index) / Double(max(1, reader.clips.count))
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.1))
                        Capsule().fill(lavender).frame(width: max(3, g.size.width * done))
                    }
                }.frame(height: 3)
            }
        }
        .padding(16).frame(width: 360)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(ink))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.1)))
        .environment(\.colorScheme, .dark)
    }
}

/// Floats over everything without taking keyboard focus from the app being read.
final class PlayerPanel: NSPanel {
    private var host: NSHostingView<PlayerView>!
    init(reader: Reader, settings: @escaping () -> Void) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 130), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host = NSHostingView(rootView: PlayerView(reader: reader, settings: settings))
        contentView = host
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = .statusBar; hidesOnDeactivate = false; isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        title = "Readout player"
    }
    override var canBecomeKey: Bool { false }
    override func mouseUp(with e: NSEvent) { super.mouseUp(with: e); remember() }
    override func sendEvent(_ e: NSEvent) { super.sendEvent(e); if e.type == .leftMouseUp { remember() } }
    private func remember() { if isVisible { UserDefaults.standard.set([frame.minX, frame.maxY], forKey: "playerCorner") } }

    func fit() {
        let size = host.fittingSize
        if isVisible {
            setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
        } else if let s = NSScreen.main?.visibleFrame {
            // Back where it was last dragged to, if that's still on screen; otherwise the top right corner.
            var corner = NSPoint(x: s.maxX - size.width - 12, y: s.maxY - 8)
            if let p = UserDefaults.standard.array(forKey: "playerCorner") as? [Double], p.count == 2,
               NSScreen.screens.contains(where: { $0.visibleFrame.contains(NSRect(x: p[0], y: p[1] - size.height, width: size.width, height: size.height)) }) { corner = NSPoint(x: p[0], y: p[1]) }
            setFrame(NSRect(x: corner.x, y: corner.y - size.height, width: size.width, height: size.height), display: true)
        }
        invalidateShadow()
    }
}

// MARK: - Shortcut

struct Shortcut: Equatable {
    var code: Int, mods: Int
    static var current: Shortcut {
        get {
            let d = UserDefaults.standard
            return d.object(forKey: "hotkeyCode") == nil ? Shortcut(code: kVK_ANSI_R, mods: optionKey) : Shortcut(code: d.integer(forKey: "hotkeyCode"), mods: d.integer(forKey: "hotkeyMods"))
        }
        set { UserDefaults.standard.set(newValue.code, forKey: "hotkeyCode"); UserDefaults.standard.set(newValue.mods, forKey: "hotkeyMods") }
    }
    var label: String {
        var s = ""
        if mods & controlKey != 0 { s += "⌃" }; if mods & optionKey != 0 { s += "⌥" }
        if mods & shiftKey != 0 { s += "⇧" }; if mods & cmdKey != 0 { s += "⌘" }
        return s + Self.name(code)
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

final class Hotkey {
    static let shared = Hotkey()
    var action: () -> Void = {}
    private var ref: EventHotKeyRef?
    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { Hotkey.shared.action() }
            return noErr
        }, 1, &spec, nil, nil)
    }
    @discardableResult func register(_ s: Shortcut) -> Bool {
        unregister()
        return RegisterEventHotKey(UInt32(s.code), UInt32(s.mods), EventHotKeyID(signature: 0x5244_4F54, id: 1), GetApplicationEventTarget(), 0, &ref) == noErr
    }
    func unregister() { if let ref { UnregisterEventHotKey(ref) }; ref = nil }
}

struct ShortcutButton: View {
    @State private var shortcut = Shortcut.current
    @State private var recording = false
    @State private var monitor: Any?
    var body: some View {
        Button(recording ? "Press the new keys…" : shortcut.label) { recording ? stop() : record() }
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
            if Hotkey.shared.register(new) { Shortcut.current = new; shortcut = new } else { NSSound.beep() }
            stop(); return nil
        }
    }
    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil; Hotkey.shared.register(Shortcut.current)
    }
}

// MARK: - Settings

struct VoiceRow: View {
    @ObservedObject var reader: Reader
    let voice: Voice
    @State private var over = false
    var body: some View {
        let chosen = reader.voice.id == voice.id
        HStack(spacing: 8) {
            IconButton(symbol: "play.fill", label: "Hear \(voice.name)", size: 11) { reader.sample(voice) }
            Button { reader.choose(voice) } label: {
                HStack(spacing: 8) {
                    Text(voice.name).fontWeight(chosen ? .semibold : .regular)
                    Text(voice.note).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if chosen { Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(lavender) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Use \(voice.name)")
        }
        .padding(.trailing, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(chosen ? lavender.opacity(0.14) : .white.opacity(over ? 0.05 : 0)))
        .onHover { over = $0 }
    }
}

struct SettingsView: View {
    @ObservedObject var reader: Reader
    @AppStorage("follow") private var follow = true
    @AppStorage("markerStyle") private var look = MarkerStyle.box.rawValue
    @State private var tab = 0
    @State private var draft = ""
    @State private var checking = false
    @State private var hasGrok = Grok.key != nil
    @State private var problem: String?
    @State private var trusted = AXIsProcessTrusted()
    @State private var canSee = CGPreflightScreenCaptureAccess()
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) { Text("Voice").tag(0); Text("Follow along").tag(1); Text("General").tag(2) }
                .pickerStyle(.segmented).labelsHidden().frame(width: 300).padding(.top, 14)
            switch tab { case 0: voiceTab; case 1: followTab; default: generalTab }
        }
        .frame(width: 460).fixedSize(horizontal: false, vertical: true)
        .tint(lavender).environment(\.colorScheme, .dark)
        .task { await reader.loadVoices() }
        .onAppear { if !trusted { tab = 2 } }
        .onReceive(poll) { _ in trusted = AXIsProcessTrusted(); canSee = CGPreflightScreenCaptureAccess() }
    }

    private var followTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) { Text("Follow along on screen"); Text("Marks what's being read and scrolls to keep it in view.").foregroundStyle(.secondary).font(.system(size: 11)) }
                Spacer()
                Toggle("Follow along on screen", isOn: $follow).toggleStyle(.switch).labelsHidden()
            }
            VStack(spacing: 8) {
                ForEach(MarkerStyle.allCases) { s in StyleRow(style: s, chosen: look == s.rawValue) { look = s.rawValue } }
            }.opacity(follow ? 1 : 0.4).disabled(!follow)
            Text("You can switch while it's reading.").font(.system(size: 11)).foregroundStyle(.secondary)
        }.padding(20)
    }

    private var generalTab: some View {
        Form {
            Section {
                permission("Accessibility", trusted, "Lets Readout see the text in your apps. Required.") {
                    _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                }
                permission("Screen Recording", canSee, "Only for apps that hide their text, such as Telegram. Optional.") {
                    CGRequestScreenCaptureAccess()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }
            } header: { Text("Permissions") }

            Section {
                LabeledContent("Read or pause") { ShortcutButton() }
                Toggle("Open at login", isOn: $atLogin).onChange(of: atLogin) { _, on in
                    do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch { atLogin = SMAppService.mainApp.status == .enabled }
                }
            } header: { Text("Using it") } footer: {
                Text("Click the menu bar icon or press the shortcut to read the message in front of you. Do it again to pause. Select text first to read only that. Right-click the icon for these settings.")
            }
        }.formStyle(.grouped)
    }

    private var voiceTab: some View {
        Form {
            Section {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach([("Free, on this Mac", [Voice.Engine.kokoro]), ("Your ElevenLabs plan", [.eleven]), ("Grok", [.grok]), ("Backup", [.mac])], id: \.0) { title, engines in
                            let group = reader.voices.filter { engines.contains($0.engine) }
                            if !group.isEmpty {
                                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 8).padding(.leading, 8)
                                ForEach(group) { VoiceRow(reader: reader, voice: $0) }
                            }
                        }
                    }
                }.frame(height: 330)
                LabeledContent("Speed") { SpeedStepper(reader: reader) }
                if hasGrok {
                    LabeledContent("Grok key") { Button("Remove") { Grok.save(nil); hasGrok = false; Task { await reader.loadVoices() } } }
                } else {
                    LabeledContent {
                        HStack {
                            SecureField("", text: $draft, prompt: Text("xai-…")).labelsHidden().onSubmit(save)
                            Button(checking ? "Checking…" : "Save", action: save).disabled(draft.trimmed.isEmpty || checking)
                        }
                    } label: { Text("Grok key"); Link("Optional. Adds Lux and 25 others", destination: URL(string: "https://console.x.ai/team/default/api-keys")!).font(.system(size: 11)) }
                    if let problem { Text(problem).foregroundStyle(.orange) }
                }
            } footer: {
                Text("Press play to hear a voice, click its name to choose it. Free voices never leave this Mac; ElevenLabs and Grok are sent the text being read. " + (reader.usage ?? ""))
            }
        }.formStyle(.grouped)
    }

    private func permission(_ name: String, _ ok: Bool, _ why: String, _ ask: @escaping () -> Void) -> some View {
        LabeledContent {
            if ok { Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(lavender) } else { Button("Turn on", action: ask) }
        } label: { Text(name); Text(why) }
    }

    private func save() {
        let k = draft.trimmed
        guard !k.isEmpty else { return }
        checking = true; problem = nil
        Task {
            do { try await Grok.check(k); Grok.save(k); hasGrok = true; draft = ""; await reader.loadVoices() } catch {
                problem = (error is VoiceError ? error.localizedDescription : "xAI couldn't be reached") + ". The key wasn't saved."
            }
            checking = false
        }
    }
}
