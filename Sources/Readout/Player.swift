// The dot: one small round button of Liquid Glass that floats while Readout reads. Its ring is the progress. The other
// controls flow out of it under the pointer, as a second piece of glass. It never shows the words: those are on the page, with the marker on them.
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
                if case .message = reader.state {} else { Circle().stroke(.white.opacity(0.22), lineWidth: 2.5) }
                if reader.state == .looking {
                    TimelineView(.animation(paused: still)) { t in
                        arc(0.25).rotationEffect(.degrees(still ? 0 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6 * 360))
                    }
                } else { arc(done) }
                if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .bold)) }
            }
            .padding(4.5).frame(width: PlayerView.size, height: PlayerView.size).contentShape(Circle())
        }
        .buttonStyle(.plain).help("\(name) (\(Shortcut.current.label))").accessibilityLabel(name)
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
            Text(String(format: "%.1f×", reader.speed)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                .frame(width: 46, height: 34).background(Capsule().fill(.white.opacity(over ? 0.16 : 0))).contentShape(Capsule())
        }
        .buttonStyle(Press()).onHover { over = $0 }.help("Change the speed")
        .accessibilityLabel("Speed").accessibilityValue(String(format: "%.1f", reader.speed))
        .accessibilityAdjustableAction { reader.nudge($0 == .increment ? 0.1 : -0.1) }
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
    @Namespace private var glass
    static let size: CGFloat = 44, gap: CGFloat = 8
    static let edge: CGFloat = 16      // clear space round the glass, for its shadow and its give when it's pressed

    private enum Beside: Equatable { case nothing, controls, message(String) }
    private var beside: Beside {
        if case .message(let m) = reader.state { return .message(m) }
        return !reader.queue.isEmpty && (source.over || spoken) ? .controls : .nothing
    }

    var body: some View {
        // Closer than the gap, two pieces of glass run together: that's how the controls come out of the dot.
        GlassEffectContainer(spacing: Self.gap - 1) {
            HStack(alignment: .top, spacing: Self.gap) {
                if source.right { dot; extra } else { extra; dot }
            }
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle()).onHover(perform: hovered)
        .contextMenu {
            if let app = source.app { Button("Go to \(app.localizedName ?? "the app")") { app.activate() } }
            Button("Settings…", action: settings)
            Button("Stop") { reader.stop() }
        }
        .animation(still ? nil : .smooth(duration: 0.3), value: beside)
        .onChange(of: beside) { resized() }
        .padding(Self.edge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: source.right ? .topLeading : .topTrailing)
        .environment(\.colorScheme, .dark)
    }

    private var dot: some View { Dot(reader: reader, over: source.over).modifier(Glass(shape: Circle())).glassEffectID("dot", in: glass) }

    /// Glass, darkened a little so that white can be read on it over a white page too, with light catching its rim.
    private struct Glass<S: InsettableShape>: ViewModifier {
        let shape: S
        var dark = 0.3
        func body(content: Content) -> some View {
            content.background(Look.ink.opacity(dark), in: shape)
                .overlay(shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.55), location: 0), .init(color: .white.opacity(0.08), location: 0.35), .init(color: .white.opacity(0.05), location: 0.65), .init(color: .white.opacity(0.35), location: 1)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1).allowsHitTesting(false))
                .glassEffect(.regular.interactive(), in: shape)
        }
    }

    @ViewBuilder private var extra: some View {
        switch beside {
        case .nothing: EmptyView()
        case .message(let m):
            Text(m).font(.system(size: 14, weight: .medium)).lineSpacing(2).frame(width: 236, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 13).padding(.horizontal, 18).modifier(Glass(shape: RoundedRectangle(cornerRadius: Self.size / 2, style: .continuous), dark: 0.42)).glassEffectID("beside", in: glass)
        case .controls:
            HStack(spacing: 0) {
                if source.right { skips; SpeedButton(reader: reader); trouble; close } else { close; trouble; SpeedButton(reader: reader); skips }
            }
            .frame(height: Self.size).padding(.horizontal, 5).modifier(Glass(shape: Capsule())).glassEffectID("beside", in: glass)
        }
    }
    private var close: some View { IconButton(symbol: "xmark", label: "Stop and close", size: 14, room: 34) { reader.stop() } }
    @ViewBuilder private var skips: some View {
        IconButton(symbol: "backward.fill", label: "Back", size: 14, room: 34) { reader.skip(-1) }
        IconButton(symbol: "forward.fill", label: "Skip", size: 14, room: 34) { reader.skip(1) }
    }
    /// Why it isn't the voice that was asked for. Settings says it in full.
    @ViewBuilder private var trouble: some View {
        if let n = reader.notice { IconButton(symbol: "exclamationmark.triangle.fill", label: n, size: 14, room: 34, action: settings) }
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
        isOpaque = false; backgroundColor = .clear; hasShadow = false   // the glass has its own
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
        alphaValue = 0; orderFrontRegardless()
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
        setFrame(spot(NSSize(width: max(size.width, frame.width), height: max(size.height, frame.height))), display: true)
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.dragging else { return }
            self.setFrame(self.spot(self.host.fittingSize), display: true)
        }
        shrink = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    /// Where the window goes for the dot to be at home.
    private func spot(_ size: NSSize) -> NSRect {
        let r = PlayerView.size / 2 + PlayerView.edge
        return NSRect(x: source.right ? home.x - r : home.x + r - size.width, y: home.y + r - size.height, width: size.width, height: size.height)
    }
    private func turn() {
        let screen = NSScreen.screens.first { $0.frame.contains(home) }
        let right = screen.map { home.x - 300 < $0.frame.minX } ?? false
        if right != source.right { source.right = right }
    }
}
