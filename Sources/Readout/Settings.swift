// Settings: the voice, how it follows along on screen, and the rest.
import SwiftUI
import VoiceCore

/// A sentence with the marker running through it.
final class PreviewText: NSView {
    static let sample = "The build is done and every check passes. Delete the old one?"
    var style: MarkerStyle? { didSet { if style != oldValue { marker.clear() } } }
    private let storage: NSTextStorage, layout = NSLayoutManager(), box = NSTextContainer(), marker = MarkerLayer()
    private(set) var step = 0
    private var timer: Timer?
    private let words: [(range: NSRange, sentence: Int)]

    init(_ style: MarkerStyle?) {
        self.style = style
        let p = NSMutableParagraphStyle(); p.lineSpacing = 6
        storage = NSTextStorage(string: Self.sample, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white, .paragraphStyle: p])
        var n = 0
        words = Match.words(Self.sample).map { w in defer { if ".?!".contains(w.text.last!) { n += 1 } }; return (NSRange(w.range, in: Self.sample), n) }
        super.init(frame: .zero)
        box.lineFragmentPadding = 0
        layout.addTextContainer(box); storage.addLayoutManager(layout)
        wantsLayer = true
        layer?.addSublayer(marker); layer?.cornerRadius = 7; layer?.masksToBounds = true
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
        box.size = NSSize(width: max(50, bounds.width - 16), height: 500)
        func rect(_ r: NSRange) -> CGRect { layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: box).offsetBy(dx: 8, dy: 8) }
        let mine = words.indices.filter { words[$0].sentence == words[step].sentence }
        // Line spacing is part of the measured height; the marker wants just the letters.
        let rects = mine.map { i -> CGRect in var r = rect(words[i].range); r.size.height = 16; return r }
        marker.show(MarkerShape(words: rects, at: step - mine[0], window: bounds), style, still: still)
    }
    override func draw(_ dirty: NSRect) {
        box.size = NSSize(width: max(50, bounds.width - 16), height: 500)
        layout.drawGlyphs(forGlyphRange: layout.glyphRange(for: box), at: NSPoint(x: 8, y: 8))
    }
}

struct MarkerPreview: NSViewRepresentable {
    let style: MarkerStyle?
    func makeNSView(context: Context) -> PreviewText { PreviewText(style) }
    func updateNSView(_ v: PreviewText, context: Context) { v.style = style }
}

/// One look, showing what it does. `nil` is not following along at all.
struct LookTile: View {
    let style: MarkerStyle?, chosen: Bool
    let choose: () -> Void
    @State private var over = false
    var body: some View {
        let name = style?.name ?? "Off", note = style?.note ?? "Only the voice, nothing marked"
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 0) {
                MarkerPreview(style: style).frame(height: 62).opacity(style == nil ? 0.6 : 1).allowsHitTesting(false).accessibilityHidden(true)
                Text(name).font(.system(size: 14, weight: .semibold)).foregroundStyle(chosen ? Look.ink : .white)
                    .padding(.horizontal, 9).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
                    .background(chosen ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(0.05)))
            }
            .background(.white.opacity(over ? 0.1 : 0.05)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(chosen ? Look.accent : .white.opacity(0.1), lineWidth: chosen ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { over = $0 }.help(note)
        .accessibilityLabel("\(name). \(note)").accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

struct SettingsView: View {
    @ObservedObject var reader: Reader
    var shortcutChanged: () -> Void = {}
    @AppStorage("follow") private var follow = true
    @AppStorage("markerStyle") private var look = MarkerStyle.box.rawValue
    @State var tab = 0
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

    private var followPage: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            ForEach(MarkerStyle.allCases) { s in LookTile(style: s, chosen: follow && look == s.rawValue) { follow = true; look = s.rawValue } }
            LookTile(style: nil, chosen: !follow) { follow = false }
        }.padding(.horizontal, 20).padding(.bottom, 20)
    }

    private var generalPage: some View {
        VStack(spacing: 16) {
            Line("Read or pause", "Select text first to read only that.") { ShortcutButton(changed: shortcutChanged) }
            LoginLine()
            permission("Accessibility", trusted, "Lets Readout see the text in your apps.") {
                _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            }
            permission("Screen Recording", canSee, "Only for apps that hide their text.") {
                CGRequestScreenCaptureAccess()
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
            }
            if hasGrok {
                Line("Grok voices") { PlainButton("Remove key") { Grok.save(nil); hasGrok = false; Task { await reader.loadVoices() } } }
            } else {
                Line("Grok voices", problem) {
                    HStack(spacing: 8) {
                        SecureField("", text: $draft, prompt: Text("xAI key")).textFieldStyle(.plain).font(.system(size: 13)).labelsHidden().onSubmit(save)
                            .padding(.horizontal, 10).padding(.vertical, 6).frame(width: 150).background(Capsule().fill(.white.opacity(0.08)))
                        if draft.trimmed.isEmpty { PlainButton("Get one") { NSWorkspace.shared.open(URL(string: "https://console.x.ai/team/default/api-keys")!) } }
                        else { PlainButton(checking ? "Checking" : "Save", on: true, action: save).disabled(checking) }
                    }
                }
            }
        }.padding(.horizontal, 20).padding(.bottom, 24)
    }

    private func permission(_ name: String, _ ok: Bool, _ why: String, _ ask: @escaping () -> Void) -> some View {
        Line(name, why) {
            if ok { Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(Look.ink, Look.accent).accessibilityLabel("On") } else { PlainButton("Turn on", on: true, action: ask) }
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
