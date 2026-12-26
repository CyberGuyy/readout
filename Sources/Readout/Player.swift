// The strip that floats while Readout reads: the words themselves, big, with the one being said marked.
import SwiftUI
import VoiceCore

/// Words that wrap like text, each its own view, so the mark can glide from one to the next.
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
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Wrap {
            ForEach(prompt.words.indices, id: \.self) { i in
                let on = marked && i == prompt.at
                Text(prompt.words[i]).font(.system(size: 18, weight: .medium, design: .serif)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(on ? Look.ink : .white)
                    .background { if on { RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Look.accent).padding(.horizontal, -3.5).padding(.vertical, -1).matchedGeometryEffect(id: "mark", in: space) } }
                    .zIndex(on ? 0 : 1)
            }
        }
        .animation(still ? nil : .spring(duration: 0.22, bounce: 0.2), value: prompt.at)
        .accessibilityElement(children: .ignore).accessibilityLabel(prompt.words.joined(separator: " "))
    }
}

/// Lines of text not there yet, with the mark looking along them.
private struct Looking: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        TimelineView(.animation(paused: still)) { t in
            Canvas { c, size in
                let at = still ? 0.3 : (t.date.timeIntervalSinceReferenceDate / 1.1).truncatingRemainder(dividingBy: 1), line = at < 0.5 ? 0 : 1
                for (i, w) in [1.0, 0.62].enumerated() {
                    c.fill(Path(roundedRect: CGRect(x: 0, y: 7 + CGFloat(i) * 27, width: size.width * w, height: 8), cornerRadius: 4), with: .color(.white.opacity(0.2)))
                    if i == line {
                        let along = (at - Double(i) * 0.5) * 2
                        c.fill(Path(roundedRect: CGRect(x: (size.width * w - 70) * along, y: 2 + CGFloat(i) * 27, width: 70, height: 18), cornerRadius: 5), with: .color(Look.accent))
                    }
                }
            }
        }.accessibilityLabel("Looking at your screen")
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
                    if part > 0 { c.drawLayer { l in l.clip(to: p); l.fill(Path(CGRect(x: r.minX, y: r.minY, width: r.width * part, height: tall)), with: .color(Look.accent)) } }
                }
            }
            .clipShape(Capsule()).contentShape(Rectangle())
            .onTapGesture { at in reader.jump(to: (0..<n).last { ends[$0] + gap * Double($0) <= at.x } ?? 0) }
        }
        .frame(height: 28).onHover { over = $0 }
        .accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(reader.index + 1) of \(reader.queue.count)")
        .accessibilityAdjustableAction { reader.skip($0 == .increment ? 1 : -1) }
    }
}

@MainActor final class Source: ObservableObject {
    @Published var app: NSRunningApplication?   // what's being read
}

struct PlayerView: View {
    @ObservedObject var reader: Reader
    @ObservedObject var source: Source
    let settings: () -> Void
    var hover: (Bool) -> Void = { _ in }
    static let width: CGFloat = 480

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Group {
                    switch reader.state {
                    case .looking: Looking().frame(height: 54)
                    case .message(let m): Text(m).font(.system(size: 17, weight: .medium, design: .serif)).lineSpacing(4).fixedSize(horizontal: false, vertical: true).frame(minHeight: 28)
                    default:
                        // Always two lines tall, so the strip doesn't jump about while it reads.
                        PromptView(prompt: prompt, marked: reader.state != .finished).id([reader.index, prompt.page])
                            .transition(.asymmetric(insertion: .offset(y: 10).combined(with: .opacity), removal: .identity))
                            .frame(minHeight: 54, alignment: .topLeading)
                    }
                }.frame(maxWidth: .infinity, alignment: .topLeading).padding(.leading, 3)
                IconButton(symbol: "xmark", label: "Stop and close", size: 12) { reader.stop() }.padding(.top, -3).padding(.trailing, -4)
            }
            .animation(.spring(duration: 0.28, bounce: 0.2), value: [reader.index, prompt.page])
            if let n = reader.notice { Label(n, systemImage: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true) }
            if !reader.queue.isEmpty { controls }
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 10).frame(width: Self.width)
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Look.ink))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.14)))
        .environment(\.colorScheme, .dark).onHover(perform: hover)
    }

    private var prompt: Prompt { reader.index < reader.queue.count ? Prompt(reader.queue[reader.index].text, word: reader.word) : Prompt("", word: 0) }

    private var controls: some View {
        HStack(spacing: 2) {
            if let app = source.app, let icon = app.icon {
                Button { app.activate() } label: { Image(nsImage: icon).resizable().frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(Press()).help("Go to \(app.localizedName ?? "the app")").accessibilityLabel("Go to \(app.localizedName ?? "the app") being read").padding(.trailing, 6)
            }
            IconButton(symbol: "backward.fill", label: "Back") { reader.skip(-1) }
            Button { reader.toggle() } label: {
                Image(systemName: reader.state == .playing ? "pause.fill" : reader.state == .finished ? "arrow.counterclockwise" : "play.fill")
                    .contentTransition(.symbolEffect(.replace)).font(.system(size: 15, weight: .bold)).foregroundStyle(Look.ink)
                    .frame(width: 44, height: 32).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Look.accent)).contentShape(Rectangle())
            }.buttonStyle(Press()).help("\(reader.state == .playing ? "Pause" : reader.state == .finished ? "Read it again" : "Carry on") (\(Shortcut.current.label))")
                .accessibilityLabel(reader.state == .playing ? "Pause" : reader.state == .finished ? "Read it again" : "Carry on")
            IconButton(symbol: "forward.fill", label: "Skip") { reader.skip(1) }
            Dashes(reader: reader).padding(.horizontal, 8)
            SpeedStepper(reader: reader)
            IconButton(symbol: "gearshape.fill", label: "Settings", action: settings).padding(.trailing, -4)
        }
    }
}

/// Floats over everything without taking keyboard focus from the app being read.
final class PlayerPanel: NSPanel {
    private var host: NSHostingView<PlayerView>!
    private var leaving = 0
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(reader: Reader, source: Source, settings: @escaping () -> Void, hover: @escaping (Bool) -> Void) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: PlayerView.width, height: 130), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host = NSHostingView(rootView: PlayerView(reader: reader, source: source, settings: settings, hover: hover))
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

    /// Drops in from the top of the screen; `fit` alone just keeps it the right height for what it's showing.
    func come() {
        leaving += 1
        let new = !isVisible
        fit()
        guard new else { alphaValue = 1; return }
        let home = frame
        if !still { setFrameOrigin(NSPoint(x: home.minX, y: home.minY + 14)) }
        alphaValue = 0; orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { c in
            c.duration = still ? 0 : 0.28; c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.4, 0.4, 1)
            animator().alphaValue = 1; animator().setFrame(home, display: true)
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
            if abs(size.height - frame.height) > 0.5 { setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true) }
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
