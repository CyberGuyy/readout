// The strip of glass that floats while Readout reads: one round button and the words. The rest of the controls
// come out when the pointer is on it. Nothing moves that doesn't have to: it sits beside something being read.
import SwiftUI
import VoiceCore

/// Words that wrap like text, each its own view, so one can be marked without the others moving.
private struct Wrap: Layout {
    var gap: CGFloat = 5.5, line: CGFloat = 5
    private func place(_ width: CGFloat, _ views: Subviews) -> (spots: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0, wide: CGFloat = 0, spots: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + s.width > width { x = 0; y += tall + line; tall = 0 }
            spots.append(CGPoint(x: x, y: y)); x += s.width + gap; tall = max(tall, s.height); wide = max(wide, x - gap)
        }
        return (spots, CGSize(width: wide, height: y + tall))
    }
    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(p.width ?? 400, subviews).size }
    func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, s) in zip(subviews, place(b.width, subviews).spots) { v.place(at: CGPoint(x: b.minX + s.x, y: b.minY + s.y), proposal: ProposedViewSize(width: b.width, height: nil)) }
    }
}

struct PromptView: View {
    let prompt: Prompt, marked: Bool
    var body: some View {
        Wrap {
            ForEach(prompt.words.indices, id: \.self) { i in
                let on = marked && i == prompt.at
                Text(prompt.words[i]).font(.system(size: 17, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    .background { if on { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Look.accent.opacity(0.36)).padding(.horizontal, -3).padding(.vertical, -1) } }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(prompt.words.joined(separator: " "))
    }
}

/// Lines of text not there yet. They keep still; the button's ring shows it's working.
private struct Looking: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach([0.94, 0.6], id: \.self) { w in GeometryReader { g in Capsule().fill(.white.opacity(0.2)).frame(width: g.size.width * w) }.frame(height: 9) }
        }.accessibilityElement().accessibilityLabel("Looking at your screen")
    }
}

/// The one button that's always there. Its ring fills as the message is read.
private struct MainButton: View {
    @ObservedObject var reader: Reader
    let over: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    private var name: String {
        switch reader.state { case .playing: "Pause"; case .paused: "Carry on"; case .finished: "Read it again"; default: "Stop" }
    }
    private var symbol: String? {
        switch reader.state { case .playing: "pause.fill"; case .paused: "play.fill"; case .finished: "arrow.counterclockwise"; case .message: "text.magnifyingglass"; default: over ? "xmark" : nil }
    }
    private var done: Double {
        guard !reader.queue.isEmpty, reader.state != .finished else { return reader.state == .finished ? 1 : 0 }
        let words = reader.index < reader.queue.count ? Match.words(reader.queue[reader.index].text).count : 1
        return (Double(reader.index) + Double(reader.word) / Double(max(1, words))) / Double(reader.queue.count)
    }
    var body: some View {
        let ready = reader.state == .paused || reader.state == .finished
        Button {
            switch reader.state { case .playing, .paused, .finished: reader.toggle(); default: reader.stop() }
        } label: {
            ZStack {
                Circle().fill(ready ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(over ? 0.16 : 0.08))).padding(ready ? 5 : 0)
                Circle().stroke(.white.opacity(0.16), lineWidth: 3).padding(1.5)
                if reader.state == .looking {
                    TimelineView(.animation(paused: still)) { t in
                        Circle().trim(from: 0, to: 0.25).stroke(Look.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round)).padding(1.5)
                            .rotationEffect(.degrees(still ? 0 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6 * 360))
                    }
                } else {
                    Circle().trim(from: 0, to: done).stroke(Look.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round)).padding(1.5).rotationEffect(.degrees(-90))
                        .animation(still ? nil : .easeOut(duration: 0.3), value: done)
                }
                if let symbol { Image(systemName: symbol).font(.system(size: 16, weight: .bold)).foregroundStyle(ready ? Look.ink : .white) }
            }
            .frame(width: 48, height: 48).contentShape(Circle())
        }
        .buttonStyle(Press())
        .help("\(name) (\(Shortcut.current.label))").accessibilityLabel(name)
    }
}

/// How far along it is, drawn as the text itself: one dash for each thing to say, as long as it is. Click one to go there.
private struct Dashes: View {
    @ObservedObject var reader: Reader
    @State private var over = false
    var body: some View {
        GeometryReader { g in
            let sizes = reader.queue.map { max(12, Double($0.text.count)) }, total = max(1, sizes.reduce(0, +)), n = sizes.count
            let gap = n > 40 ? 0.0 : n > 16 ? 1.5 : 3.0, wide = max(1, g.size.width - gap * Double(max(0, n - 1)))
            let ends = sizes.reduce(into: [0.0]) { $0.append($0.last! + $1 / total * wide) }
            let done = reader.state == .finished ? Double(n) : Double(reader.index) + Double(reader.word) / Double(max(1, reader.index < n ? Match.words(reader.queue[reader.index].text).count : 1))
            Canvas { c, size in
                let tall = over ? 8.0 : 5.0
                for i in 0..<n {
                    let r = CGRect(x: ends[i] + gap * Double(i), y: (size.height - tall) / 2, width: ends[i + 1] - ends[i], height: tall), p = Path(roundedRect: r, cornerRadius: gap == 0 ? 0 : min(tall / 2, r.width / 2))
                    c.fill(p, with: .color(.white.opacity(0.22)))
                    let part = min(1, max(0, done - Double(i)))
                    if part > 0 { c.drawLayer { l in l.clip(to: p); l.fill(Path(CGRect(x: r.minX, y: r.minY, width: r.width * part, height: tall)), with: .color(.white)) } }
                }
            }
            .clipShape(Capsule()).contentShape(Rectangle())
            .onTapGesture { at in reader.jump(to: (0..<n).last { ends[$0] + gap * Double($0) <= at.x } ?? 0) }
        }
        .frame(height: 28).onHover { over = $0 }.help("Click to jump")
        .accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(reader.index + 1) of \(reader.queue.count)")
        .accessibilityAdjustableAction { reader.skip($0 == .increment ? 1 : -1) }
    }
}

@MainActor final class Source: ObservableObject {
    @Published var app: NSRunningApplication?   // what's being read
    @Published var over = false                 // the pointer is on the strip
}

struct PlayerView: View {
    @ObservedObject var reader: Reader
    @ObservedObject var source: Source
    let settings: () -> Void
    var hover: (Bool) -> Void = { _ in }, resized: () -> Void = {}
    @State private var leaving: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityVoiceOverEnabled) private var spoken
    static let width: CGFloat = 520, shape = RoundedRectangle(cornerRadius: 27, style: .continuous)

    /// Everything's out, rather than only the words.
    private var open: Bool { !reader.queue.isEmpty && (source.over || spoken) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                MainButton(reader: reader, over: source.over)
                Group {
                    switch reader.state {
                    case .looking: Looking()
                    case .message(let m): Text(m).font(.system(size: 16, weight: .medium)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                    default:
                        PromptView(prompt: prompt, marked: reader.state != .finished).id([reader.index, prompt.page])
                            .transition(.asymmetric(insertion: .opacity, removal: .identity))
                    }
                }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)   // always two lines tall, so it doesn't jump about while it reads
                    .animation(.easeOut(duration: 0.2), value: [reader.index, prompt.page])
                if reader.queue.isEmpty { close }
            }
            if let n = reader.notice { Label(n, systemImage: "exclamationmark.triangle.fill").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).padding(.top, 10).padding(.leading, 4) }
            if open { controls.padding(.top, 10).transition(.opacity) }
        }
        .padding(.leading, 14).padding(.trailing, 18).padding(.top, 14).padding(.bottom, open ? 9 : 14).frame(width: Self.width)
        .foregroundStyle(.white)
        .background(Look.ink.opacity(0.5), in: Self.shape)   // glass alone is too pale to read on over a white page
        .glassEffect(.regular.tint(Look.ink.opacity(0.6)), in: Self.shape)
        .contentShape(Self.shape).onHover(perform: hovered)
        .animation(still ? nil : .easeOut(duration: 0.2), value: open)
        .onChange(of: open) { resized() }
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private var prompt: Prompt { reader.index < reader.queue.count ? Prompt(reader.queue[reader.index].text, word: reader.word) : Prompt("", word: 0) }
    private var close: some View { IconButton(symbol: "xmark", label: "Stop and close", size: 12) { reader.stop() }.padding(.trailing, -6) }

    /// Opens at once, but waits a moment before closing, so passing over the edge doesn't make it flap.
    private func hovered(_ on: Bool) {
        hover(on); leaving?.cancel()
        if on { source.over = true } else { leaving = Task { try? await Task.sleep(for: .seconds(0.5)); if !Task.isCancelled { source.over = false } } }
    }

    private var controls: some View {
        HStack(spacing: 2) {
            if let app = source.app, let icon = app.icon {
                Button { app.activate() } label: { Image(nsImage: icon).resizable().frame(width: 26, height: 26).contentShape(Rectangle()) }
                    .buttonStyle(Press()).help("Go to \(app.localizedName ?? "the app")").accessibilityLabel("Go to \(app.localizedName ?? "the app") being read").frame(width: 48).padding(.trailing, 8)
            }
            IconButton(symbol: "backward.fill", label: "Back") { reader.skip(-1) }
            IconButton(symbol: "forward.fill", label: "Skip") { reader.skip(1) }
            Dashes(reader: reader).padding(.horizontal, 10)
            SpeedStepper(reader: reader)
            IconButton(symbol: "gearshape.fill", label: "Settings", action: settings).padding(.leading, 6)
            close
        }
    }
}

/// Floats over everything without taking keyboard focus from the app being read.
final class PlayerPanel: NSPanel {
    private var host: NSHostingView<PlayerView>!
    private var leaving = 0, shrink: DispatchWorkItem?
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(reader: Reader, source: Source, settings: @escaping () -> Void, hover: @escaping (Bool) -> Void) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: PlayerView.width, height: 130), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host = NSHostingView(rootView: PlayerView(reader: reader, source: source, settings: settings, hover: hover, resized: { [weak self] in DispatchQueue.main.async { self?.fit() } }))
        contentView = host
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = .statusBar; hidesOnDeactivate = false; isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        title = "Readout player"
    }
    override var canBecomeKey: Bool { false }
    override func sendEvent(_ e: NSEvent) {
        super.sendEvent(e)
        if e.type == .leftMouseUp, isVisible { UserDefaults.standard.set([frame.midX, frame.maxY], forKey: "playerTop") }
    }

    /// Fades in; `fit` alone just keeps it the right height for what it's showing.
    func come() {
        leaving += 1
        let new = !isVisible
        fit()
        guard new else { alphaValue = 1; return }
        alphaValue = 0; orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { c in
            c.duration = still ? 0 : 0.2; animator().alphaValue = 1
        }
    }
    func go() {
        guard isVisible else { return }
        leaving += 1
        let now = leaving
        NSAnimationContext.runAnimationGroup({ c in c.duration = still ? 0 : 0.16; animator().alphaValue = 0 }) { [weak self] in
            MainActor.assumeIsolated { if let self, self.leaving == now { self.orderOut(nil) } }
        }
    }

    func fit() {
        let size = host.fittingSize
        if isVisible {
            // Room to grow comes first; when it closes, the window waits for the glass to get there.
            shrink?.cancel()
            func take() { setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true); invalidateShadow() }
            if size.height > frame.height + 0.5 { take() }
            let w = DispatchWorkItem { [weak self] in if let self, abs(size.height - self.frame.height) > 0.5 { take() } else { self?.invalidateShadow() } }
            shrink = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
        } else if let s = NSScreen.main?.visibleFrame {
            // Back where it was last dragged to, if that's still on screen; otherwise the top right corner.
            func at(_ x: Double, _ top: Double) -> NSRect { NSRect(x: x - size.width / 2, y: top - size.height, width: size.width, height: size.height) }
            var place = at(s.maxX - size.width / 2 - 12, s.maxY - 10)
            if let p = UserDefaults.standard.array(forKey: "playerTop") as? [Double], p.count == 2, NSScreen.screens.contains(where: { $0.visibleFrame.contains(at(p[0], p[1])) }) { place = at(p[0], p[1]) }
            setFrame(place, display: true)
        }
        invalidateShadow()
    }
}
