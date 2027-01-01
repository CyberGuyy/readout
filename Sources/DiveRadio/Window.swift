// The window Skydive types into, and the settings.
import SwiftUI
import VoiceCore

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
            case .file(let url): Button("Open") { NSWorkspace.shared.open(url) }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(Look.accent)
            default: EmptyView()
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(live ? Look.accent.opacity(0.14) : .white.opacity(over ? 0.04 : 0)))
        .contentShape(Rectangle()).onHover { over = $0 }
    }

    private var symbol: String {
        switch entry.kind { case .said: "waveform"; case .note: "pencil.line"; case .file: "doc.text"; case .problem: "exclamationmark.triangle.fill"; case .help: "questionmark.circle" }
    }
    private var tint: Color { entry.kind == .problem ? .orange : live ? Look.accent : .white.opacity(0.6) }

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
        out[a..<out.characters.index(a, offsetBy: n)].backgroundColor = Look.accent.opacity(0.45)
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
        }.buttonStyle(Press()).foregroundStyle(.white.opacity(0.9)).onHover { over = $0 }.help(help).accessibilityLabel(help)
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
        switch reader.state { case .playing: return "Speaking"; case .paused: return "Paused"; case .message(let m): return m; default: return "Ready" }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                HStack(spacing: 8) {
                    Image(systemName: radio.page != nil ? "doc.text" : talking ? "waveform" : "circle.fill")
                        .font(.system(size: talking || radio.page != nil ? 14 : 9, weight: .bold)).symbolEffect(.variableColor.iterative, isActive: talking && radio.page == nil)
                    Text(status).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                }.foregroundStyle(talking || radio.page != nil ? Look.accent : .white)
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
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(focus.on ? Look.accent : .white.opacity(0.15), lineWidth: focus.on ? 2 : 1))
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
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Look.ink))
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

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var radio: Radio
    @State var tab = 0
    @State private var copied = false
    @State private var text = Guide.instructions

    var body: some View {
        SettingsFrame(["Skydive", "Voice"], at: $tab) { if tab == 0 { skydive } else { VoicePage(reader: radio.reader) } }
    }

    private var skydive: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView { Text(text).font(.system(size: 13)).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(14) }
                .frame(height: 210).background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.08)))
            Card {
                Line("Teach Skydive to use this", "Paste it in the ChatGPT app: Skydive settings, Custom instructions, Edit.") {
                    PlainButton(copied ? "Copied" : "Copy instructions", on: true) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); copied = true }
                }
                Line("Go to the box") { ShortcutButton { text = Guide.instructions; copied = false } }
                Line("Read notes aloud") { Toggle("Read notes aloud", isOn: $radio.readNotes).toggleStyle(.switch).labelsHidden() }
                Line("Mute the mic while it speaks", "For when Skydive answers its own voice. Works on the Mac's speakers. You can't talk over it.") {
                    Toggle("Mute the mic while it speaks", isOn: $radio.muteMic).toggleStyle(.switch).labelsHidden().disabled(!Mic.canMute)
                }
                LoginLine()
            }
        }.padding(.horizontal, 20).padding(.bottom, 24)
    }
}
