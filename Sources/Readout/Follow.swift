// The marker that sits on the word being spoken, in the app being read, and keeps it in view.
import AppKit
import ApplicationServices

/// A word on screen: which text element it's in, and where in that element's text.
struct Spot: Equatable { let element: AXUIElement; let range: NSRange }

// MARK: - Matching what's said to what's written

enum Match {
    /// Words as separated by spaces, with where each starts.
    static func words(_ s: String) -> [(text: Substring, range: Range<String.Index>)] {
        s.split(whereSeparator: \.isWhitespace).map { ($0, $0.startIndex..<$0.endIndex) }
    }
    private static func bare(_ s: some StringProtocol) -> String { String(s.lowercased().unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil }) }

    /// For each word in `a`, its partner in `b`: the best in-order pairing, since cleaning up text
    /// for speech drops, adds and shortens words ("/Users/x/main.swift" is said as "main.swift").
    static func pair(_ a: [Substring], _ b: [Substring]) -> [Int?] {
        let x = a.map(bare), y = b.map(bare), n = x.count, m = y.count
        guard n > 0, m > 0, n * m < 2_000_000 else { return Array(repeating: nil, count: n) }
        func score(_ i: Int, _ j: Int) -> Int32 {
            if x[i].isEmpty || y[j].isEmpty { return 0 }
            if x[i] == y[j] { return 4 }
            return min(x[i].count, y[j].count) > 1 && (x[i].contains(y[j]) || y[j].contains(x[i])) ? 3 : 0
        }
        var best = [Int32](repeating: 0, count: (n + 1) * (m + 1))
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                let s = score(i, j)
                best[i * (m + 1) + j] = max(best[(i + 1) * (m + 1) + j], best[i * (m + 1) + j + 1], s > 0 ? s + best[(i + 1) * (m + 1) + j + 1] : 0)
            }
        }
        var out = [Int?](repeating: nil, count: n), i = 0, j = 0
        while i < n, j < m {
            let here = best[i * (m + 1) + j], s = score(i, j)
            if s > 0, here == s + best[(i + 1) * (m + 1) + j + 1] { out[i] = j; i += 1; j += 1 }
            else if here == best[(i + 1) * (m + 1) + j] { i += 1 } else { j += 1 }
        }
        return out
    }

    /// Where each spoken word sits on screen. Words that were added for speech stay on the one before.
    static func spots(_ spoken: String, _ pieces: [Piece]) -> [Spot?] {
        let said = words(spoken).map(\.text)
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

// MARK: - When each word is said

enum Timing {
    /// Start of each word in seconds, judged by length and punctuation, for voices that don't report it.
    static func guess(_ text: String, _ seconds: Double) -> [Double] {
        var at = 0.0, starts: [Double] = []
        for w in Match.words(text) {
            starts.append(at)
            at += Double(w.text.count) + 1 + (".!?:".contains(w.text.last!) ? 5 : ",;".contains(w.text.last!) ? 2 : 0)
        }
        return starts.map { $0 / max(at, 1) * seconds }
    }

    /// Carries timings from the words as spoken ("ninety nine percent") back to the words as written ("99%").
    static func carry(_ written: String, _ spoken: String, _ times: [Double]) -> [Double]? {
        let a = Match.words(written).map(\.text), b = Match.words(spoken).map(\.text)
        guard !times.isEmpty, times.count == b.count else { return nil }
        var next = 0
        return Match.pair(a, b).map { hit in
            let k = min(hit ?? next, times.count - 1)
            next = k + 1
            return times[k]
        }
    }

    /// ElevenLabs reports a start time for every character it was sent.
    static func letters(_ text: String, _ characters: [String], _ starts: [Double]) -> [Double]? {
        guard characters.count == starts.count, characters.joined() == text else { return nil }
        var at: [Double] = []
        for (c, s) in zip(characters, starts) { at += Array(repeating: s, count: c.unicodeScalars.count) }
        return Match.words(text).map { at[text.unicodeScalars.distance(from: text.startIndex, to: $0.range.lowerBound)] }
    }

    /// Kokoro reports how long each sound lasts. Sounds are grouped into words by the gaps between them.
    static func sounds(_ text: String, normalized: String?, ids: [Int32], durations: [Int32], seconds: Double) -> [Double]? {
        let total = durations.reduce(0) { $0 + Int($1) }, space: Int32 = 16   // 1 to 15 are punctuation, 0 marks the ends
        guard ids.count == durations.count, total > 0 else { return nil }
        var starts: [Double] = [], inside = false, at = 0
        for (id, d) in zip(ids, durations) {
            if id == space || id == 0 { inside = false } else if id > space, !inside { starts.append(Double(at) / Double(total) * seconds); inside = true }
            at += Int(d)
        }
        // "$15" is spoken as "fifteen dollars", so go through the spelled-out text.
        let said = Match.words(text).map(\.text), full = Match.words(normalized ?? text).map(\.text)
        guard !starts.isEmpty, !full.isEmpty else { return nil }
        var next = 0
        return Match.pair(said, full).map { hit in
            let k = min(hit ?? next, full.count - 1)
            next = k + 1
            return starts[min(starts.count - 1, starts.count == full.count ? k : k * starts.count / full.count)]
        }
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
    private var following = true            // false once David scrolls away, until the words are back in view
    private var scrolledTo: AXUIElement?
    private(set) var rect: CGRect?          // where the marker is, for the checks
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
            if abs(e.scrollingDeltaY) > 1 { MainActor.assumeIsolated { self?.following = false } }
        }
    }

    func begin(_ app: NSRunningApplication, composer: AXUIElement?) {
        self.app = app; self.composer = composer; following = true; scrolledTo = nil
    }

    /// Called many times a second while reading, so the marker also keeps up with scrolling and moving windows.
    func show(_ cue: Cue?) {
        guard let cue, let app, Self.on, anywhere || NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { hide(); return }
        if busy { return }
        busy = true
        let now = round, composer = composer, style = style ?? .chosen
        queue.async {
            let found = Self.find(cue, composer, sentence: style != .box && style != .underline)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.busy = false
                guard now == self.round else { return }
                if let found { self.following = true; self.scrolledTo = nil; self.draw(found, style) } else {
                    self.rect = nil; self.marker.clear()
                    // One nudge per paragraph, and never against David's own scrolling.
                    if self.following, !cue.paused, self.scrolledTo.map({ !CFEqual($0, cue.spot.element) }) ?? true {
                        self.scrolledTo = cue.spot.element
                        self.queue.async { AXUIElementPerformAction(cue.spot.element, "AXScrollToVisible" as CFString) }
                    }
                }
            } }
        }
    }

    /// Where the drawing really ends up on screen, counted from the top, for the checks.
    var drawnAt: CGRect? {
        guard let view = panel.contentView, let main = NSScreen.screens.first, let shape = marker.outline else { return nil }
        CATransaction.flush()
        let inView = view.convertFromLayer(marker.convert(shape, to: view.layer)), r = panel.convertToScreen(view.convert(inView, to: nil))
        return CGRect(x: r.minX, y: main.frame.maxY - r.maxY, width: r.width, height: r.height)
    }

    func hide() {
        round += 1; busy = false; rect = nil; marker.clear()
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

    nonisolated private static func bounds(_ s: Spot) -> CGRect? {
        var range = CFRange(location: s.range.location, length: s.range.length), out: AnyObject?, r = CGRect.zero
        guard AXUIElementCopyParameterizedAttributeValue(s.element, "AXBoundsForRange" as CFString, AXValueCreate(.cfRange, &range)!, &out) == .success,
              let out, CFGetTypeID(out) == AXValueGetTypeID() else { return nil }
        AXValueGetValue(out as! AXValue, .cgRect, &r)
        return r.width > 1 && r.height > 1 ? r : nil
    }

    /// Nil when the word being said can't be seen right now.
    nonisolated private static func find(_ cue: Cue, _ composer: AXUIElement?, sentence: Bool) -> MarkerShape? {
        guard let here = visible(cue.spot.element, composer) else { return nil }
        // Chrome only knows where whole paragraphs are.
        guard let word = bounds(cue.spot) else { return MarkerShape(words: [here.seen], at: 0, exact: false, window: here.window, paused: cue.paused) }
        guard word.midY > here.seen.minY, word.midY < here.seen.maxY else { return nil }
        var rects = [word], at = 0
        if sentence {
            rects = []
            var known: [(AXUIElement, CGRect?)] = []
            for (i, s) in cue.words.enumerated() {
                if i == cue.at { at = rects.count; rects.append(word); continue }
                if !known.contains(where: { CFEqual($0.0, s.element) }) { known.append((s.element, visible(s.element, composer)?.seen)) }
                if let seen = known.first(where: { CFEqual($0.0, s.element) })?.1, let r = bounds(s), r.midY > seen.minY, r.midY < seen.maxY { rects.append(r) }
            }
        }
        return MarkerShape(words: rects, at: at, window: here.window, paused: cue.paused)
    }

    private func draw(_ found: MarkerShape, _ style: MarkerStyle) {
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
        marker.show(shape, style, still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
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
