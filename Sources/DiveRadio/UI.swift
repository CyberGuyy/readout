// The window Skydive types into, and the settings.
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

// MARK: - The window

struct BoxView: NSViewRepresentable {
    let box: Box
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSScrollView()
        s.drawsBackground = false; s.hasVerticalScroller = true; s.autohidesScrollers = true; s.scrollerStyle = .overlay
        s.documentView = box
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {}
}

struct EntryRow: View {
    let entry: Entry, live: Bool
    @ObservedObject var reader: Reader
    let again: () -> Void
    @State private var over = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint).frame(width: 18)
            Text(marked).font(.system(size: 15, weight: live ? .medium : .regular)).lineSpacing(3)
                .foregroundStyle(.white.opacity(live ? 1 : 0.8)).frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            switch entry.kind {
            case .said, .note: if over && !live { IconButton(symbol: "arrow.counterclockwise", label: "Say it again", size: 11, action: again).frame(height: 14) }
            case .file(let url): Button("Open") { NSWorkspace.shared.open(url) }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(lavender)
            default: EmptyView()
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(live ? lavender.opacity(0.14) : .white.opacity(over ? 0.04 : 0)))
        .contentShape(Rectangle()).onHover { over = $0 }
    }

    private var symbol: String {
        switch entry.kind { case .said: "waveform"; case .note: "pencil.line"; case .file: "doc.text"; case .problem: "exclamationmark.triangle.fill"; case .help: "questionmark.circle" }
    }
    private var tint: Color { entry.kind == .problem ? .orange : live ? lavender : .white.opacity(0.6) }

    /// The word being heard gets the same soft box as in Readout.
    private var marked: AttributedString {
        var out = AttributedString(entry.text)
        guard live, reader.index < reader.queue.count else { return out }
        let mine = reader.queue.enumerated().filter { $0.element.tag == entry.id }
        let counts = mine.map { Match.words($0.element.text).count }, words = Match.words(entry.text), extra = entry.kind == .note ? 1 : 0   // "Noted:"
        guard entry.kind == .said || entry.kind == .note, counts.reduce(0, +) == words.count + extra else { return out }
        let at = zip(mine, counts).filter { $0.0.offset < reader.index }.map(\.1).reduce(0, +) + reader.word - extra
        guard words.indices.contains(at) else { return out }
        let from = entry.text.distance(from: entry.text.startIndex, to: words[at].range.lowerBound), n = words[at].text.count
        let a = out.characters.index(out.startIndex, offsetBy: from)
        out[a..<out.characters.index(a, offsetBy: n)].backgroundColor = lavender.opacity(0.45)
        return out
    }
}

struct Chip: View {
    let label: String, help: String, action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 11).padding(.vertical, 6)
                .background(Capsule().fill(.white.opacity(over ? 0.16 : 0.09))).contentShape(Capsule())
        }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.9)).onHover { over = $0 }.help(help).accessibilityLabel(help)
    }
}

struct RadioView: View {
    @ObservedObject var radio: Radio
    @ObservedObject var reader: Reader
    @ObservedObject var focus: Focus
    let settings: () -> Void, close: () -> Void
    @State private var empty = true

    private var talking: Bool { reader.state == .playing }
    private var status: String {
        if let p = radio.page { return "Writing \(p.lastPathComponent)" }
        switch reader.state { case .playing: return "Speaking"; case .paused: return "Paused"; case .message(let m): return m; case .idle: return "Ready" }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                HStack(spacing: 8) {
                    Image(systemName: radio.page != nil ? "doc.text" : talking ? "waveform" : "circle.fill")
                        .font(.system(size: talking || radio.page != nil ? 14 : 9, weight: .bold)).symbolEffect(.variableColor.iterative, isActive: talking && radio.page == nil)
                    Text(status).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                }.foregroundStyle(talking || radio.page != nil ? lavender : .white)
                Spacer(minLength: 8)
                if talking || reader.state == .paused {
                    IconButton(symbol: talking ? "pause.fill" : "play.fill", label: talking ? "Pause" : "Carry on") { reader.toggle() }
                    IconButton(symbol: "stop.fill", label: "Stop") { reader.stop() }
                }
                IconButton(symbol: "folder.fill", label: "Notes and files") {
                    try? FileManager.default.createDirectory(at: radio.home, withIntermediateDirectories: true); NSWorkspace.shared.open(radio.home)
                }
                IconButton(symbol: "gearshape.fill", label: "Settings", action: settings)
                IconButton(symbol: "xmark", label: "Hide", size: 12, action: close)
            }.padding(.leading, 18).padding(.trailing, 10).padding(.top, 12).padding(.bottom, 8)

            if let n = reader.notice { Text(n).font(.system(size: 13)).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.bottom, 6) }

            if radio.page == nil {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            if radio.entries.isEmpty { EntryRow(entry: Self.welcome, live: false, reader: reader) {} }
                            ForEach(radio.entries) { e in
                                EntryRow(entry: e, live: talking && reader.index < reader.queue.count && reader.queue[reader.index].tag == e.id, reader: reader) { radio.again(e) }.id(e.id)
                            }
                        }.padding(.horizontal, 8)
                    }
                    .defaultScrollAnchor(.bottom)
                    .onChange(of: radio.entries.last?.id) { _, id in if let id { scroll.scrollTo(id, anchor: .bottom) } }
                }.frame(maxHeight: .infinity)
            } else if let last = radio.entries.last, last.kind == .problem {
                EntryRow(entry: last, live: false, reader: reader) {}.padding(.horizontal, 8)
            }

            ZStack(alignment: .topLeading) {
                BoxView(box: radio.box)
                if empty {
                    Text(radio.page == nil ? "Type here, then Return to speak" : "Type the contents, then /done").font(.system(size: 15)).foregroundStyle(.white.opacity(0.55))
                        .padding(.leading, 11).padding(.top, 10).allowsHitTesting(false)
                }
            }
            .frame(height: radio.page == nil ? 64 : nil).frame(maxHeight: radio.page == nil ? 64 : .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(focus.on ? lavender : .white.opacity(0.15), lineWidth: focus.on ? 2 : 1))
            .padding(.horizontal, 12).padding(.top, 6)
            .onReceive(NotificationCenter.default.publisher(for: NSText.didChangeNotification, object: radio.box)) { _ in empty = radio.box.string.isEmpty }

            HStack(spacing: 6) {
                if radio.page == nil {
                    Chip(label: "/note", help: "Write a note") { start("/note ") }
                    Chip(label: "/file", help: "Make a file") { start("/file ") }
                    Chip(label: "/stop", help: "Stop the voice") { reader.stop() }
                    Spacer()
                    SpeedStepper(reader: reader).foregroundStyle(.white)
                } else {
                    Chip(label: "/done", help: "Save the file") { radio.finishPage() }
                    Spacer()
                }
            }.padding(.horizontal, 12).padding(.vertical, 10)
        }
        .frame(minWidth: 340, minHeight: 300)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ink))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14)))
        .environment(\.colorScheme, .dark)
    }
    private static let welcome = Entry(kind: .help, text: Guide.commands)
    private func start(_ s: String) { focus.take(); radio.box.string = s; radio.box.setSelectedRange(NSRange(location: s.count, length: 0)) }
}

/// Whether typing goes to the box right now.
@MainActor final class Focus: ObservableObject { @Published var on = false; var take: () -> Void = {} }

/// Floats over everything and takes the keyboard without bringing its app to the front.
final class RadioPanel: NSPanel, NSWindowDelegate {
    private let radio: Radio, focus = Focus()
    init(radio: Radio, settings: @escaping () -> Void) {
        self.radio = radio
        super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 420), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: RadioView(radio: radio, reader: radio.reader, focus: focus, settings: settings) { [weak self] in self?.orderOut(nil) })
        host.sizingOptions = [.minSize]
        contentView = host; delegate = self; focus.take = { [weak self] in self?.come() }
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = .floating; hidesOnDeactivate = false; isMovableByWindowBackground = true; isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        title = "Dive Radio"; setAccessibilityTitle("Dive Radio")
        if let s = NSScreen.main?.visibleFrame { setFrameOrigin(NSPoint(x: s.maxX - frame.width - 16, y: s.minY + 16)) }
        setFrameAutosaveName("radio")
    }
    override var canBecomeKey: Bool { true }
    func windowDidBecomeKey(_ n: Notification) { makeFirstResponder(radio.box); focus.on = true; radio.reader.warmUp() }
    func windowDidResignKey(_ n: Notification) { focus.on = false }
    /// Always comes and takes the keyboard, never hides: an agent that presses it twice should end up in the same place.
    func come() { makeKeyAndOrderFront(nil); makeFirstResponder(radio.box) }
}

// MARK: - Shortcut

struct Shortcut: Equatable {
    var code: Int, mods: Int
    static var current: Shortcut {
        get {
            let d = UserDefaults.standard
            return d.object(forKey: "hotkeyCode") == nil ? Shortcut(code: kVK_ANSI_S, mods: optionKey) : Shortcut(code: d.integer(forKey: "hotkeyCode"), mods: d.integer(forKey: "hotkeyMods"))
        }
        set { UserDefaults.standard.set(newValue.code, forKey: "hotkeyCode"); UserDefaults.standard.set(newValue.mods, forKey: "hotkeyMods") }
    }
    var label: String {
        var s = ""
        if mods & controlKey != 0 { s += "⌃" }; if mods & optionKey != 0 { s += "⌥" }
        if mods & shiftKey != 0 { s += "⇧" }; if mods & cmdKey != 0 { s += "⌘" }
        return s + Self.name(code)
    }
    /// Spelled out for the instructions: "Option + S".
    var spoken: String {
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
        return RegisterEventHotKey(UInt32(s.code), UInt32(s.mods), EventHotKeyID(signature: 0x4456_5244, id: 1), GetApplicationEventTarget(), 0, &ref) == noErr
    }
    func unregister() { if let ref { UnregisterEventHotKey(ref) }; ref = nil }
}

struct ShortcutButton: View {
    var changed: () -> Void = {}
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
    @ObservedObject var radio: Radio
    @ObservedObject var reader: Reader
    @State private var tab = 0
    @State private var copied = false
    @State private var text = Guide.instructions
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) { Text("Skydive").tag(0); Text("Voice").tag(1) }.pickerStyle(.segmented).labelsHidden().frame(width: 220).padding(.top, 14)
            if tab == 0 { skydive } else { voice }
        }
        .frame(width: 480).fixedSize(horizontal: false, vertical: true).tint(lavender).environment(\.colorScheme, .dark)
        .task { await reader.loadVoices() }
    }

    private var skydive: some View {
        Form {
            Section {
                ScrollView { Text(text).font(.system(size: 13)).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 200)
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); copied = true
                } label: {
                    // Drawn by hand: the system's own button goes nearly invisible when this window isn't in front.
                    Label(copied ? "Copied" : "Copy instructions", systemImage: copied ? "checkmark" : "doc.on.doc").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(ink).padding(.horizontal, 14).padding(.vertical, 8).background(Capsule().fill(lavender)).contentShape(Capsule())
                }.buttonStyle(.plain)
            } header: { Text("Teach Skydive to use this") } footer: {
                Text("Paste it in the ChatGPT app: Skydive settings, Custom instructions, Edit.").font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
            }
            Section {
                LabeledContent("Go to the box") { ShortcutButton { text = Guide.instructions; copied = false } }
                Toggle("Read notes aloud", isOn: $radio.readNotes)
                Toggle(isOn: $radio.muteMic) { Text("Mute the mic while it speaks"); Text("For when Skydive answers its own voice. Works on the Mac's speakers. You can't talk over it.").foregroundStyle(.white.opacity(0.7)) }.disabled(!Mic.canMute)
                Toggle("Open at login", isOn: $atLogin).onChange(of: atLogin) { _, on in
                    do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch { atLogin = SMAppService.mainApp.status == .enabled }
                }
            }
        }.formStyle(.grouped)
    }

    private var voice: some View {
        Form {
            Section {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach([("Free, on this Mac", Voice.Engine.kokoro), ("Your ElevenLabs plan", .eleven), ("Grok", .grok), ("Backup", .mac)], id: \.0) { title, engine in
                            let group = reader.voices.filter { $0.engine == engine }
                            if !group.isEmpty {
                                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 8).padding(.leading, 8)
                                ForEach(group) { VoiceRow(reader: reader, voice: $0) }
                            }
                        }
                    }
                }.frame(height: 340)
                LabeledContent("Speed") { SpeedStepper(reader: reader) }
            } footer: { Text("Free voices never leave this Mac. ElevenLabs and Grok are sent the words being spoken. " + (reader.usage ?? "")) }
        }.formStyle(.grouped)
    }
}
