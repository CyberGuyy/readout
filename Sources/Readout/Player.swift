// The dot: one small round button that floats while Readout reads. Its ring is the progress. The other controls slide
// out beside it under the pointer. It never shows the words: those are on the page, with the marker on them.
import SwiftUI
import VoiceCore

@MainActor final class Source: ObservableObject {
    @Published var app: NSRunningApplication?   // what's being read
    @Published var over = false                 // the pointer is on the dot
    @Published var right = false                // the controls come out to the right, because there's no room on the left
}

private struct Dot: View {
    @ObservedObject var reader: Reader
    let over: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    private var name: String {
        switch reader.state { case .playing: "Pause"; case .paused: "Carry on"; case .finished: "Read it again"; case .message: "Close"; default: "Stop" }
    }
    private var symbol: String? {
        switch reader.state { case .playing: "pause.fill"; case .paused: "play.fill"; case .finished: "arrow.counterclockwise"; case .message: "xmark"; default: over ? "xmark" : nil }
    }
    private var done: Double {
        if reader.state == .finished { return 1 }
        guard reader.index < reader.queue.count else { return 0 }
        // By length, so a short line doesn't move it as far as a long paragraph.
        let sizes = reader.queue.map { Double($0.text.count) }, words = Match.words(reader.queue[reader.index].text).count
        return (sizes[..<reader.index].reduce(0, +) + sizes[reader.index] * Double(reader.word) / Double(max(1, words))) / max(1, sizes.reduce(0, +))
    }
    var body: some View {
        Button {
            switch reader.state { case .playing, .paused, .finished: reader.toggle(); default: reader.stop() }
        } label: {
            ZStack {
                if case .message = reader.state {} else { Circle().stroke(.white.opacity(0.2), lineWidth: 2.5) }
                if reader.state == .looking {
                    TimelineView(.animation(paused: still)) { t in
                        arc(0.25).rotationEffect(.degrees(still ? 0 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6 * 360))
                    }
                } else { arc(done) }
                if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .bold)) }
            }
            .padding(3).frame(width: PlayerView.size, height: PlayerView.size).contentShape(Circle())
        }
        .buttonStyle(Press()).help("\(name) (\(Shortcut.current.label))").accessibilityLabel(name)
        .accessibilityValue(reader.queue.isEmpty ? "" : "\(Int(done * 100)) percent read")
    }
    private func arc(_ to: Double) -> some View {
        Circle().trim(from: 0, to: to).stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
    }
}

/// Goes round the usual speeds. Settings has the ones in between.
private struct SpeedButton: View {
    @ObservedObject var reader: Reader
    @State private var over = false
    private static let steps = [1, 1.2, 1.5, 1.8, 2]
    var body: some View {
        Button { reader.speed = Self.steps.first { $0 > reader.speed + 0.01 } ?? Self.steps[0] } label: {
            Text(String(format: "%.1f×", reader.speed)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .frame(width: 42, height: 28).background(Capsule().fill(.white.opacity(over ? 0.12 : 0))).contentShape(Capsule())
        }
        .buttonStyle(Press()).onHover { over = $0 }.help("Change the speed")
        .accessibilityLabel("Speed").accessibilityValue(String(format: "%.1f", reader.speed))
        .accessibilityAdjustableAction { reader.nudge($0 == .increment ? 0.1 : -0.1) }
    }
}

/// A circle that stretches. Drawn as a path: SwiftUI's own rounded rectangle leaves stray lines when it's this round.
struct Pill: Shape {
    var inset: CGFloat = 0
    func path(in r: CGRect) -> Path {
        let r = r.insetBy(dx: inset, dy: inset), k = min(PlayerView.size / 2 - inset, r.width / 2, r.height / 2)
        return Path { p in
            p.addArc(center: CGPoint(x: r.minX + k, y: r.minY + k), radius: k, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            p.addArc(center: CGPoint(x: r.maxX - k, y: r.minY + k), radius: k, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
            p.addArc(center: CGPoint(x: r.maxX - k, y: r.maxY - k), radius: k, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            p.addArc(center: CGPoint(x: r.minX + k, y: r.maxY - k), radius: k, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            p.closeSubpath()
        }
    }
}

struct PlayerView: View {
    @ObservedObject var reader: Reader
    @ObservedObject var source: Source
    let settings: () -> Void
    var hover: (Bool) -> Void = { _ in }, resized: () -> Void = {}
    @State private var leaving: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityVoiceOverEnabled) private var spoken
    static let size: CGFloat = 40, shape = Pill()

    private enum Beside: Equatable { case nothing, controls, message(String) }
    private var beside: Beside {
        if case .message(let m) = reader.state { return .message(m) }
        return !reader.queue.isEmpty && (source.over || spoken) ? .controls : .nothing
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if source.right { dot; extra } else { extra; dot }
        }
        .foregroundStyle(.white)
        .background(Look.ink, in: Self.shape).overlay(Pill(inset: 0.5).stroke(.white.opacity(0.16)).allowsHitTesting(false))
        .contentShape(Self.shape).onHover(perform: hovered)
        .contextMenu {
            if let app = source.app { Button("Go to \(app.localizedName ?? "the app")") { app.activate() } }
            Button("Settings…", action: settings)
            Button("Stop") { reader.stop() }
        }
        .animation(still ? nil : .easeOut(duration: 0.18), value: beside)
        .onChange(of: beside) { resized() }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: source.right ? .topLeading : .topTrailing)
        .environment(\.colorScheme, .dark)
    }

    private var dot: some View { Dot(reader: reader, over: source.over) }

    @ViewBuilder private var extra: some View {
        switch beside {
        case .nothing: EmptyView()
        case .message(let m):
            Text(m).font(.system(size: 14, weight: .medium)).lineSpacing(2).frame(width: 236, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 11).padding(source.right ? .trailing : .leading, 18).padding(source.right ? .leading : .trailing, 4).transition(.opacity)
        case .controls:
            HStack(spacing: 2) {
                if source.right { skips; SpeedButton(reader: reader); trouble; close } else { close; trouble; SpeedButton(reader: reader); skips }
            }
            .frame(height: Self.size).padding(.horizontal, 6).transition(.opacity)
        }
    }
    private var close: some View { IconButton(symbol: "xmark", label: "Stop and close", size: 12) { reader.stop() } }
    @ViewBuilder private var skips: some View {
        IconButton(symbol: "backward.fill", label: "Back") { reader.skip(-1) }
        IconButton(symbol: "forward.fill", label: "Skip") { reader.skip(1) }
    }
    /// Why it isn't the voice that was asked for. Settings says it in full.
    @ViewBuilder private var trouble: some View {
        if let n = reader.notice { IconButton(symbol: "exclamationmark.triangle.fill", label: n, size: 12, action: settings) }
    }

    /// Opens at once, but waits a moment before closing, so passing over the edge doesn't make it flap.
    private func hovered(_ on: Bool) {
        hover(on); leaving?.cancel()
        if on { source.over = true } else { leaving = Task { try? await Task.sleep(for: .seconds(0.4)); if !Task.isCancelled { source.over = false } } }
    }
}

/// Floats over everything without taking keyboard focus from the app being read. The dot itself never moves unless it's
/// dragged: the window grows and shrinks away from it.
final class PlayerPanel: NSPanel {
    private var host: NSHostingView<PlayerView>!
    private let source: Source
    private var leaving = 0, shrink: DispatchWorkItem?
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private(set) var home = NSPoint.zero                       // the middle of the dot, on the screen
    private var grip: (pointer: NSPoint, home: NSPoint)?, dragging = false
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }     // the checks have their own

    init(reader: Reader, source: Source, settings: @escaping () -> Void, hover: @escaping (Bool) -> Void) {
        self.source = source
        super.init(contentRect: NSRect(x: 0, y: 0, width: PlayerView.size, height: PlayerView.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host = NSHostingView(rootView: PlayerView(reader: reader, source: source, settings: settings, hover: hover, resized: { [weak self] in DispatchQueue.main.async { self?.fit() } }))
        contentView = host
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = .statusBar; hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        title = "Readout player"
    }
    override var canBecomeKey: Bool { false }

    /// The whole thing is a button, so a drag has to be told from a click here.
    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown: grip = (pointer(), home); dragging = false; super.sendEvent(e)
        case .leftMouseDragged:
            guard let grip else { return super.sendEvent(e) }
            let now = pointer(), by = NSPoint(x: now.x - grip.pointer.x, y: now.y - grip.pointer.y)
            if !dragging {
                guard hypot(by.x, by.y) > 4 else { return }
                dragging = true
                // Let go of the button somewhere else, so it doesn't count as a press.
                for t in [NSEvent.EventType.leftMouseDragged, .leftMouseUp] {
                    if let away = NSEvent.mouseEvent(with: t, location: NSPoint(x: -9999, y: -9999), modifierFlags: [], timestamp: e.timestamp, windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) { super.sendEvent(away) }
                }
            }
            home = NSPoint(x: grip.home.x + by.x, y: grip.home.y + by.y)
            setFrameOrigin(spot(frame.size).origin)
        case .leftMouseUp where dragging:
            dragging = false; grip = nil
            UserDefaults.standard.set([home.x, home.y], forKey: "dot")
            turn(); fit()
        default: if e.type == .leftMouseUp { grip = nil }; super.sendEvent(e)
        }
    }

    /// Fades in; `fit` alone just keeps it the right size for what it's showing.
    func come() {
        leaving += 1
        guard !isVisible else { fit(); alphaValue = 1; return }
        // Back where it was last dragged to, if that's still on screen. Otherwise the top right, clear of a window's own buttons.
        if let s = NSScreen.main?.visibleFrame { home = NSPoint(x: s.maxX - 36, y: s.maxY - 84) }
        if let p = UserDefaults.standard.array(forKey: "dot") as? [Double], p.count == 2, NSScreen.screens.contains(where: { $0.visibleFrame.contains(NSPoint(x: p[0], y: p[1])) }) { home = NSPoint(x: p[0], y: p[1]) }
        show()
    }
    /// Shown where `home` is.
    func show(at p: NSPoint? = nil) {
        if let p { home = p }
        turn(); source.over = false
        setFrame(spot(host.fittingSize), display: true)
        alphaValue = 0; orderFrontRegardless(); invalidateShadow()
        NSAnimationContext.runAnimationGroup { c in c.duration = still ? 0 : 0.2; animator().alphaValue = 1 }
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
        guard isVisible else { return }
        // Room to grow comes first; when it closes, the window waits for the drawing to get there.
        shrink?.cancel()
        let size = host.fittingSize
        setFrame(spot(NSSize(width: max(size.width, frame.width), height: max(size.height, frame.height))), display: true); invalidateShadow()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.dragging else { return }
            self.setFrame(self.spot(self.host.fittingSize), display: true); self.invalidateShadow()
        }
        shrink = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }

    /// Where the window goes for the dot to be at home.
    private func spot(_ size: NSSize) -> NSRect {
        let r = PlayerView.size / 2
        return NSRect(x: source.right ? home.x - r : home.x + r - size.width, y: home.y + r - size.height, width: size.width, height: size.height)
    }
    private func turn() {
        let screen = NSScreen.screens.first { $0.frame.contains(home) }
        let right = screen.map { home.x - 300 < $0.frame.minX } ?? false
        if right != source.right { source.right = right }
    }
}
