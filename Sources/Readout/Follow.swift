// The marker that sits on the word being spoken, in the app being read, and keeps it in view.
import AppKit
import ApplicationServices
import VoiceCore

/// A place on screen: a word, by the text element it's in and where in that element's text. Or with no range, a whole picture.
struct Spot: Equatable { let element: AXUIElement; let range: NSRange? }

extension Match {
    /// Where each spoken word sits on screen. Words that were added for speech stay on the one before.
    static func spots(_ spoken: String, _ pieces: [Piece]) -> [Spot?] {
        let said = words(spoken).map(\.text)
        if let p = pieces.first, p.text.isEmpty { return said.map { _ in Spot(element: p.element, range: nil) } }
        var written: [Substring] = [], places: [Spot] = []
        for p in pieces {
            for w in words(p.text) { written.append(w.text); places.append(Spot(element: p.element, range: NSRange(w.range, in: p.text))) }
        }
        let found = pair(said, written).map { $0.map { places[$0] } }
        guard let first = found.compactMap({ $0 }).first else {
            // Nothing in common, such as "There's a 12-line code block here": mark the whole thing.
            return said.map { _ in pieces.first.map { Spot(element: $0.element, range: NSRange(location: 0, length: ($0.text as NSString).length)) } }
        }
        var last = first
        return found.map { if let s = $0 { last = s }; return last }
    }
}

// MARK: - The marker

/// The sentence being read, as places on screen, and which of its words is being said.
struct Cue { let words: [Spot]; let at: Int; let paused: Bool; var spot: Spot { words[at] } }

@MainActor final class Follower {
    static var on: Bool { UserDefaults.standard.object(forKey: "follow") as? Bool ?? true }

    private var app: NSRunningApplication?
    private var composer: AXUIElement?      // the message box, which floats over the end of the chat
    private let panel: NSPanel, marker = MarkerLayer()
    private let queue = DispatchQueue(label: "readout.follow", qos: .userInteractive)
    private var busy = false, round = 0
    private var following = true            // false once you scroll away, until the words are back in view
    private var scrolledTo: AXUIElement?
    private var cue: Cue?, found: Found?, drift = Drift()
    private(set) var rect: CGRect?          // where the marker is, and on which word, for the checks
    private(set) var spot: Spot?
    var anywhere = false                    // checks run without the app in front
    var style: MarkerStyle?                 // checks step through all of them

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false; panel.ignoresMouseEvents = true
        panel.level = .floating; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        // Counts down from the top, as Accessibility does. It has to be the view that's flipped: AppKit undoes it on the layer.
        final class FromTheTop: NSView { override var isFlipped: Bool { true } }
        let view = FromTheTop(); view.wantsLayer = true; panel.contentView = view
        view.layer?.addSublayer(marker)
        NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            guard let c = e.cgEvent, !e.modifierFlags.contains(.control) else { return }   // ⌃ zooms
            // The same sums Chrome does: points from a trackpad, 40 to a line from a wheel.
            let fine = e.hasPreciseScrollingDeltas, by = fine ? Double(c.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) : e.deltaY * 40
            MainActor.assumeIsolated { self?.scrolled(by, eased: !fine, at: c.location) }
        }
    }

    func begin(_ app: NSRunningApplication, composer: AXUIElement?) {
        self.app = app; self.composer = composer; following = true; scrolledTo = nil; found = nil
    }

    /// Called many times a second while reading, so the marker also keeps up with scrolling and moving windows.
    func show(_ cue: Cue?) {
        guard let cue, let app, Self.on, anywhere || NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { hide(); return }
        self.cue = cue
        look()
    }

    /// The page moved under a pointer at `p`. The marker goes with it straight away, without waiting for the app to say so.
    func scrolled(_ by: Double, eased: Bool = false, at p: CGPoint) {
        if abs(by) > 1 { following = false }
        guard by != 0, cue != nil, let found, found.view.contains(p) else { return }
        drift.scroll(by, eased: eased, at: Self.now)
        place(found)
        look()
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Asks the app where the words are.
    private func look() {
        guard !busy, let cue else { return }
        busy = true
        let now = round, composer = composer, style = style ?? .chosen, last = found
        queue.async {
            let found = Self.find(cue, composer, last, sentence: style != .box && style != .underline)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.busy = false
                guard now == self.round else { return }
                if let found {
                    if found.cue.spot != last?.cue.spot { if let was = found.was { self.drift.carry(found.y - was) } else { self.drift = Drift(found.y) } }
                    self.drift.report(found.y, at: Self.now)
                }
                self.found = found
                self.place(found)
            } }
        }
    }

    /// Puts the marker where the words are by now.
    private func place(_ found: Found?) {
        let moving = drift.moving(Self.now)
        if let found, let shape = found.shape(moving ? drift.y - found.y : 0, moving) {
            if !moving { following = true; scrolledTo = nil }
            spot = found.cue.spot; draw(shape, style ?? .chosen, moving: moving); return
        }
        rect = nil; marker.clear()
        // One nudge per paragraph, and never against your own scrolling.
        guard let cue = found?.cue ?? cue, following, !moving, !cue.paused, scrolledTo.map({ !CFEqual($0, cue.spot.element) }) ?? true else { return }
        scrolledTo = cue.spot.element
        queue.async { AXUIElementPerformAction(cue.spot.element, "AXScrollToVisible" as CFString) }
    }

    /// Where the drawing really ends up on screen, counted from the top, for the checks.
    var drawnAt: CGRect? {
        guard let view = panel.contentView, let main = NSScreen.screens.first, let shape = marker.outline else { return nil }
        CATransaction.flush()
        let inView = view.convertFromLayer(marker.convert(shape, to: view.layer)), r = panel.convertToScreen(view.convert(inView, to: nil))
        return CGRect(x: r.minX, y: main.frame.maxY - r.maxY, width: r.width, height: r.height)
    }

    func hide() {
        round += 1; busy = false; cue = nil; found = nil; rect = nil; marker.clear()
        guard panel.isVisible else { return }
        let now = round   // let it fade before the window goes
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in if let self, self.round == now { self.panel.orderOut(nil) } }
    }

    /// The part of an element that can be seen: not scrolled away, not under the message box.
    nonisolated private static func visible(_ e: AXUIElement, _ composer: AXUIElement?) -> (seen: CGRect, window: CGRect)? {
        guard var seen = AX.frame(e), seen.height > 1, seen.width > 1 else { return nil }
        var window = CGRect.null
        if let w = AX.element(e, "AXWindow"), let f = AX.frame(w) { window = f; seen = seen.intersection(f) }
        if let c = composer, let f = AX.frame(c), f.height > 1, f.minX < seen.maxX, f.maxX > seen.minX, f.minY > seen.minY {
            seen.size.height = min(seen.height, f.minY - 14 - seen.minY)
        }
        return seen.isNull || seen.height <= 8 ? nil : (seen, window)
    }

    nonisolated static func bounds(_ s: Spot) -> CGRect? {
        guard let at = s.range else { return nil }
        var range = CFRange(location: at.location, length: at.length), out: AnyObject?, r = CGRect.zero
        guard AXUIElementCopyParameterizedAttributeValue(s.element, "AXBoundsForRange" as CFString, AXValueCreate(.cfRange, &range)!, &out) == .success,
              let out, CFGetTypeID(out) == AXValueGetTypeID() else { return nil }
        AXValueGetValue(out as! AXValue, .cgRect, &r)
        return r.width > 1 && r.height > 1 ? r : nil
    }

    /// What the app said: where the words are, whether or not they can be seen.
    private struct Found {
        let cue: Cue, y: Double, was: Double?       // the word's top, and by the same telling that of the word before it
        let words: [(rect: CGRect, seen: Bool)], at: Int
        let exact: Bool, window: CGRect, view: CGRect, scroller: AXUIElement?

        /// Nil when the word being said can't be seen. What the app says about that is out of date while the page moves.
        func shape(_ dy: Double, _ moving: Bool) -> MarkerShape? {
            if !exact, moving { return nil }        // a paragraph's frame stops at the edge of the page, so there's no telling
            func shown(_ w: (rect: CGRect, seen: Bool)) -> Bool { (moving || w.seen) && w.rect.midY + dy > view.minY && w.rect.midY + dy < view.maxY }
            guard shown(words[at]) else { return nil }
            return MarkerShape(words: words.filter(shown).map { $0.rect.offsetBy(dx: 0, dy: dy) }, at: words[..<at].filter(shown).count,
                               exact: exact, picture: cue.spot.range == nil, window: window, paused: cue.paused)
        }
    }

    /// The part of the window a text scrolls in.
    nonisolated private static func scroller(_ e: AXUIElement) -> AXUIElement? {
        var up = e, best: (rank: Int, element: AXUIElement)?
        for _ in 0..<80 {
            guard let parent = AX.element(up, "AXParent") else { break }
            up = parent
            let role = AX.attr(up, "AXRole") as? String
            if role == "AXWindow" { break }
            let rank = AX.attr(up, "AXDescription") as? String == "Conversation" ? 4 : AX.attr(up, "AXSubrole") as? String == "AXLandmarkMain" ? 3 : role == "AXScrollArea" ? 2 : role == "AXWebArea" ? 1 : 0
            // A page inside a page moves with the outer one.
            if rank > 0, rank > best?.rank ?? 0 || (rank == 1 && best?.rank == 1) { best = (rank, up) }
        }
        return best?.element
    }

    nonisolated private static func find(_ cue: Cue, _ composer: AXUIElement?, _ last: Found?, sentence: Bool) -> Found? {
        let spot = cue.spot, here = visible(spot.element, composer)
        let scroller = last.flatMap { CFEqual($0.cue.spot.element, spot.element) ? $0.scroller : nil } ?? scroller(spot.element)
        let window = here?.window ?? AX.element(spot.element, "AXWindow").flatMap(AX.frame) ?? .null
        var view = window.isNull ? CGRect.infinite : window
        if let f = scroller.flatMap(AX.frame), f.height > 1 { view = view.intersection(f) }
        if let f = composer.flatMap(AX.frame), f.height > 1, f.minX < view.maxX, f.maxX > view.minX, f.minY > view.minY { view.size.height = min(view.height, f.minY - 14 - view.minY) }
        // Chrome only knows where whole paragraphs are.
        guard let word = bounds(spot) else {
            return here.map { Found(cue: cue, y: $0.seen.minY, was: nil, words: [($0.seen, true)], at: 0, exact: false, window: window, view: view, scroller: scroller) }
        }
        func seen(_ r: CGRect, _ part: CGRect?) -> Bool { part.map { r.midY > $0.minY && r.midY < $0.maxY } ?? false }
        var words = [(rect: word, seen: seen(word, here?.seen))], at = 0
        if sentence {
            words = []
            var known: [(AXUIElement, CGRect?)] = [(spot.element, here?.seen)]
            for (i, s) in cue.words.enumerated() {
                if i == cue.at { at = words.count; words.append((word, seen(word, here?.seen))); continue }
                if !known.contains(where: { CFEqual($0.0, s.element) }) { known.append((s.element, visible(s.element, composer)?.seen)) }
                if let r = bounds(s) { words.append((r, seen(r, known.first { CFEqual($0.0, s.element) }?.1))) }
            }
        }
        let was = last.flatMap { $0.exact && $0.cue.spot != spot ? bounds($0.cue.spot).map { Double($0.minY) } : nil }
        return Found(cue: cue, y: word.minY, was: was, words: words, at: at, exact: true, window: window, view: view, scroller: scroller)
    }

    private func draw(_ found: MarkerShape, _ style: MarkerStyle, moving: Bool) {
        guard let main = NSScreen.screens.first else { return }
        let w = found.words[found.at]
        // Accessibility counts down from the top of the main screen; windows count up from the bottom.
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: w.midX, y: main.frame.maxY - w.midY)) }) else { marker.clear(); return }
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
        if !panel.isVisible { panel.orderFrontRegardless() }
        rect = w
        let dx = -screen.frame.minX, dy = screen.frame.maxY - main.frame.maxY
        var shape = found
        shape.words = found.words.map { $0.offsetBy(dx: dx, dy: dy) }
        shape.window = found.window.isNull ? .zero : found.window.offsetBy(dx: dx, dy: dy)
        marker.show(shape, style, moving: moving, still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

extension AX {
    static func frame(_ e: AXUIElement) -> CGRect? {
        var p = CGPoint.zero, s = CGSize.zero
        guard let a = attr(e, "AXPosition"), let b = attr(e, "AXSize"), CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID() else { return nil }
        AXValueGetValue(a as! AXValue, .cgPoint, &p); AXValueGetValue(b as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }
}
