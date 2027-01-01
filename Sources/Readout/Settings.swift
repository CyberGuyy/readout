// Settings: the voice, how it follows along on screen, and the rest.
import SwiftUI
import VoiceCore

/// A sentence with the marker running through it.
final class PreviewText: NSView {
    static let edge = 22.0, height = 98.0
    static let sample = "The build is done and every check passes. Should I delete the old one, or keep it for now?"
    var style: MarkerStyle? { didSet { if style != oldValue { marker.clear() } } }
    private let storage: NSTextStorage, layout = NSLayoutManager(), box = NSTextContainer(), marker = MarkerLayer()
    private(set) var step = 0
    private var timer: Timer?
    private let words: [(range: NSRange, sentence: Int)]

    init(_ style: MarkerStyle?) {
        self.style = style
        let p = NSMutableParagraphStyle(); p.lineSpacing = 8
        storage = NSTextStorage(string: Self.sample, attributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.white, .paragraphStyle: p])
        var n = 0
        words = Match.words(Self.sample).map { w in defer { if ".?!".contains(w.text.last!) { n += 1 } }; return (NSRange(w.range, in: Self.sample), n) }
        super.init(frame: .zero)
        box.lineFragmentPadding = 0
        layout.addTextContainer(box); storage.addLayoutManager(layout)
        wantsLayer = true
        layer?.addSublayer(marker); layer?.cornerRadius = 14; layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        timer?.invalidate(); timer = nil
        guard window != nil else { return }
        let t = Timer(timeInterval: 0.27, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.advance() } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func advance(still: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        guard window == nil || window!.isVisible else { return }
        step = (step + 1) % words.count
        mark(still: still)
    }
    func mark(still: Bool) {
        guard let style else { return }
        box.size = NSSize(width: max(50, bounds.width - 2 * Self.edge), height: 500)
        func rect(_ r: NSRange) -> CGRect { layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: box).offsetBy(dx: Self.edge, dy: Self.edge) }
        let mine = words.indices.filter { words[$0].sentence == words[step].sentence }
        // Line spacing is part of the measured height; the marker wants just the letters.
        let rects = mine.map { i -> CGRect in var r = rect(words[i].range); r.size.height = 22; return r }
        marker.show(MarkerShape(words: rects, at: step - mine[0], window: bounds), style, still: still)
    }
    override func draw(_ dirty: NSRect) {
        box.size = NSSize(width: max(50, bounds.width - 2 * Self.edge), height: 500)
        layout.drawGlyphs(forGlyphRange: layout.glyphRange(for: box), at: NSPoint(x: Self.edge, y: Self.edge))
    }
}

struct MarkerPreview: NSViewRepresentable {
    let style: MarkerStyle?
    func makeNSView(context: Context) -> PreviewText { PreviewText(style) }
    func updateNSView(_ v: PreviewText, context: Context) { v.style = style }
}

/// One look to pick. `nil` is not following along at all.
struct LookButton: View {
    let style: MarkerStyle?, chosen: Bool
    let choose: () -> Void, hover: (Bool) -> Void
    @State private var over = false
    var body: some View {
        let name = style?.name ?? "Off"
        Button(action: choose) {
            Text(name).font(.system(size: 14, weight: .semibold)).foregroundStyle(chosen ? Look.ink : .white)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(chosen ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(over ? 0.14 : 0.07))))
                .contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { over = $0; hover($0) }
        .accessibilityLabel("\(name). \(style.told)").accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
extension MarkerStyle? {
    var told: String { self?.note ?? "Only the voice, nothing marked" }
}

struct SettingsView: View {
    @ObservedObject var reader: Reader
    var shortcutChanged: () -> Void = {}
    @AppStorage("follow") private var follow = true
    @AppStorage("markerStyle") private var look = MarkerStyle.box.rawValue
    @AppStorage("keepRecordings") private var keep = true
    @State var tab = 0
    @State private var peek: MarkerStyle??
    @State private var draft = ""
    @State private var checking = false
    @State private var hasGrok = Grok.key != nil
    @State private var problem: String?
    @State private var trusted = AXIsProcessTrusted()
    @State private var canSee = CGPreflightScreenCaptureAccess()
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        SettingsFrame(["Voice", "Follow along", "General"], at: $tab) {
            switch tab { case 0: VoicePage(reader: reader); case 1: followPage; default: generalPage }
        }
        .onAppear { if !trusted { tab = 2 } }
        .onReceive(poll) { _ in trusted = AXIsProcessTrusted(); canSee = CGPreflightScreenCaptureAccess() }
    }

    /// One big preview: of the look in use, or of the one under the pointer.
    private var followPage: some View {
        let looks: [MarkerStyle?] = MarkerStyle.allCases + [nil], chosen = follow ? MarkerStyle(rawValue: look) : nil, shown = peek ?? chosen
        return VStack(spacing: 14) {
            VStack(spacing: 12) {
                MarkerPreview(style: shown).frame(height: PreviewText.height).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.28))).accessibilityHidden(true)
                Text(shown.told).font(.system(size: 14))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(looks, id: \.self) { s in
                    LookButton(style: s, chosen: s == chosen) { follow = s != nil; if let s { look = s.rawValue } } hover: { on in if on { peek = .some(s) } else if peek == .some(s) { peek = nil } }
                }
            }
        }.padding(.horizontal, 24).padding(.bottom, 24)
    }

    private var generalPage: some View {
        VStack(spacing: 14) {
            Card {
                Line("Read or pause", "Select text first to read only that.") { ShortcutButton(changed: shortcutChanged) }
                Line("Read from any word", "While it's reading, hold ⌥ and click the word.") { Text("⌥ click").font(.system(size: 13, weight: .semibold)) }
                Line("Keep recordings", "On this Mac, for 30 days.") {
                    HStack(spacing: 12) {
                        PlainButton("Show") { Recordings.show() }
                        Toggle("Keep recordings", isOn: $keep).toggleStyle(.switch).labelsHidden()
                    }
                }
                LoginLine()
            }
            Card {
                permission("Accessibility", trusted, "Lets Readout see the text in your apps.") {
                    _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                }
                permission("Screen Recording", canSee, "Only for apps that hide their text.") {
                    CGRequestScreenCaptureAccess()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }
            }
            Card {
                if hasGrok {
                    Line("Grok voices") { PlainButton("Remove key") { Grok.save(nil); hasGrok = false; Task { await reader.loadVoices() } } }
                } else {
                    Line("Grok voices", problem) {
                        HStack(spacing: 8) {
                            SecureField("", text: $draft, prompt: Text("xAI key").foregroundStyle(.white.opacity(0.7))).textFieldStyle(.plain).font(.system(size: 13)).labelsHidden().onSubmit(save)
                                .padding(.horizontal, 12).padding(.vertical, 6).frame(width: 160).background(Capsule().fill(.black.opacity(0.28)))
                            if draft.trimmed.isEmpty { PlainButton("Get one") { NSWorkspace.shared.open(URL(string: "https://console.x.ai/team/default/api-keys")!) } }
                            else { PlainButton(checking ? "Checking" : "Save", on: true, action: save).disabled(checking) }
                        }
                    }
                }
            }
        }.padding(.horizontal, 24).padding(.bottom, 24)
    }

    private func permission(_ name: String, _ ok: Bool, _ why: String, _ ask: @escaping () -> Void) -> some View {
        Line(name, why) {
            if ok { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Look.accent).padding(.trailing, 4).accessibilityLabel("On") } else { PlainButton("Turn on", on: true, action: ask) }
        }
    }

    private func save() {
        let k = draft.trimmed
        guard !k.isEmpty, !checking else { return }
        checking = true; problem = nil
        Task {
            do { try await Grok.check(k); Grok.save(k); hasGrok = true; draft = ""; await reader.loadVoices() } catch {
                problem = (error is VoiceError ? error.localizedDescription : "xAI couldn't be reached") + ". The key wasn't saved."
            }
            checking = false
        }
    }
}
