// Pointing at a word to read from: while Readout is active, hold ⌥ and the word under the pointer gets an outline.
// Click it and the voice carries on from there. Nothing here runs, or listens, the rest of the time.
import AppKit
import ApplicationServices
import VoiceCore

@MainActor final class Aim {
    struct Hit { let spot: Spot, rect: CGRect }   // the rect counts down from the top of the main screen, as Accessibility does

    var pick: (Spot, NSRunningApplication) -> Void = { _, _ in }
    var active = false { didSet { if active != oldValue { active ? listen() : stop() } } }

    private var monitors: [Any] = []
    private var held = false, busy = false, next: CGPoint?
    private var hit: Hit?
    private let queue = DispatchQueue(label: "readout.aim", qos: .userInteractive)
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let outline = CALayer(), edge = CALayer()

    init() {
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false; panel.ignoresMouseEvents = true
        panel.level = .floating; panel.hidesOnDeactivate = false; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let v = NSView(); v.wantsLayer = true; panel.contentView = v
        // White with a dark line round it, so it shows on any page.
        edge.borderColor = NSColor.black.withAlphaComponent(0.45).cgColor; edge.borderWidth = 1; edge.cornerRadius = 7
        outline.borderColor = NSColor.white.cgColor; outline.borderWidth = 2; outline.cornerRadius = 6
        v.layer?.addSublayer(edge); v.layer?.addSublayer(outline)
    }

    private func listen() {
        func on(_ m: NSEvent.EventTypeMask, _ f: @escaping @MainActor (NSEvent) -> Void) {
            if let t = NSEvent.addGlobalMonitorForEvents(matching: m, handler: { e in MainActor.assumeIsolated { f(e) } }) { monitors.append(t) }
        }
        on(.flagsChanged) { [weak self] e in
            guard let self else { return }
            self.held = Self.only(e.modifierFlags)
            // Not for the moment ⌥ is down on its way to ⌥R.
            if self.held { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in if let self, self.held { self.look(Self.pointer) } } } else { self.clear() }
        }
        on(.mouseMoved) { [weak self] e in if let self, self.held, Self.only(e.modifierFlags) { self.look(Self.pointer) } }
        on(.scrollWheel) { [weak self] _ in self?.clear() }
        on(.leftMouseDown) { [weak self] e in
            guard let self, Self.only(e.modifierFlags), let app = Self.front else { return }
            let at = Self.pointer
            if let h = self.hit, h.rect.insetBy(dx: -4, dy: -4).contains(at) { self.clear(); self.pick(h.spot, app); return }
            self.queue.async { let h = Self.find(at, app.processIdentifier); DispatchQueue.main.async { if let h, self.active { self.clear(); self.pick(h.spot, app) } } }
        }
    }
    private func stop() { monitors.forEach(NSEvent.removeMonitor); monitors = []; held = false; clear() }
    private func clear() { hit = nil; next = nil; if panel.isVisible { panel.orderOut(nil) } }

    private static func only(_ f: NSEvent.ModifierFlags) -> Bool { f.intersection([.option, .command, .control, .shift]) == .option }
    private static var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }
    private static var front: NSRunningApplication? { NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 } }

    private func look(_ p: CGPoint) {
        if let hit, hit.rect.contains(p) { return }
        guard !busy else { next = p; return }
        guard let pid = Self.front?.processIdentifier else { return }
        busy = true; next = nil
        queue.async {
            let found = Self.find(p, pid)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.busy = false
                guard self.active, self.held else { return }
                if let n = self.next { self.look(n); return }
                self.hit = found
                if let found { self.show(found.rect) } else if self.panel.isVisible { self.panel.orderOut(nil) }
            } }
        }
    }
    private func show(_ r: CGRect) {
        guard let main = NSScreen.screens.first else { return }
        let f = CGRect(x: r.minX, y: main.frame.maxY - r.maxY, width: r.width, height: r.height).insetBy(dx: -5, dy: -4)
        panel.setFrame(f, display: false)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        edge.frame = CGRect(origin: .zero, size: f.size); outline.frame = edge.frame.insetBy(dx: 1, dy: 1)
        CATransaction.commit()
        panel.orderFrontRegardless()
    }

    // MARK: Finding the word

    /// The word at a point on the screen, in an app's text. Nil over buttons, sidebars and the message box.
    nonisolated static func find(_ p: CGPoint, _ pid: pid_t) -> Hit? {
        let app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 0.5)
        var raw: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &raw) == .success, let raw else { return nil }
        let line = text(raw, p, 4), e = line ?? raw, s = line.flatMap { AX.attr($0, "AXValue") as? String } ?? ""
        /// Anywhere on a picture is the picture.
        func whole(_ e: AXUIElement) -> Hit? { AX.frame(e).flatMap { $0.width >= 90 ? Hit(spot: Spot(element: e, range: nil), rect: $0) : nil } }
        var up = e, picture = AX.attr(raw, "AXRole") as? String == "AXImage" ? whole(raw) : nil, plain = true
        for _ in 0..<60 {
            guard let parent = AX.element(up, "AXParent") else { break }
            let role = AX.attr(parent, "AXRole") as? String ?? "", sub = AX.attr(parent, "AXSubrole") as? String ?? ""
            if role == "AXTable" || sub == "AXCodeStyleGroup" { plain = false }
            if plain, AX.attr(parent, "AXRoleDescription") as? String == "figure" { picture = whole(parent) }
            if picture != nil, role == "AXButton" { up = parent; continue }   // click to enlarge
            if Pick.controls.contains(role) || Pick.neverDescend.contains(role) || Pick.chrome.contains(sub) { return nil }
            if role == "AXWebArea" || role == "AXWindow" { break }
            up = parent
        }
        if let picture { return picture }
        let words = Match.words(s).map { Spot(element: e, range: NSRange($0.range, in: s)) }
        guard !words.isEmpty else { return nil }
        if let i = nearest(p, words.count, { Follower.bounds(words[$0]) }), let r = Follower.bounds(words[i]) { return Hit(spot: words[i], rect: r) }
        return AX.frame(e).map { Hit(spot: words[0], rect: $0) }   // Chrome only knows where whole paragraphs are
    }
    nonisolated private static func text(_ e: AXUIElement, _ p: CGPoint, _ depth: Int) -> AXUIElement? {
        if AX.attr(e, "AXRole") as? String == "AXStaticText" { return e }
        guard depth > 0, let kids = AX.attr(e, "AXChildren") as? [AXUIElement], kids.count < 60 else { return nil }
        for k in kids where AX.frame(k)?.contains(p) == true { if let t = text(k, p, depth - 1) { return t } }
        return nil
    }
    /// Words run in reading order, so a few looks are enough to find the one at a point, or the one beside a gap.
    nonisolated static func nearest(_ p: CGPoint, _ count: Int, _ rect: (Int) -> CGRect?) -> Int? {
        var lo = 0, hi = count - 1, best: Int?
        while lo <= hi {
            let mid = (lo + hi) / 2
            guard let r = rect(mid) else { return nil }
            best = mid
            if p.y < r.minY || (p.y <= r.maxY && p.x < r.minX) { hi = mid - 1 }
            else if p.y > r.maxY || p.x > r.maxX { lo = mid + 1 } else { return mid }
        }
        return best
    }
}

extension Narration {
    /// The spoken word for a place on screen. Some words aren't said, such as the folders in a path: then it's the next one that is.
    func word(at s: Spot) -> (index: Int, word: Int)? {
        var before: (Int, Int)?
        for (i, row) in spots.enumerated() {
            for (w, x) in row.enumerated() {
                guard let x, CFEqual(x.element, s.element) else { continue }
                guard let here = x.range, let there = s.range else { return (i, w) }
                if NSMaxRange(here) > there.location { return (i, w) }
                before = (i, w)
            }
        }
        if let before { return before }
        // Something inside a picture, or its caption.
        var up = s.element
        for _ in 0..<12 {
            guard let parent = AX.element(up, "AXParent") else { break }
            for (i, row) in spots.enumerated() { if let w = row.firstIndex(where: { $0.map { $0.range == nil && CFEqual($0.element, parent) } ?? false }) { return (i, w) } }
            up = parent
        }
        return nil
    }
}

extension Pick {
    /// The message a piece of text is in. Outside a chat, everything from that text on.
    static func around(_ root: Node, _ e: AXUIElement) -> [Block]? {
        func path(_ n: Node) -> [Node]? {
            if let x = n.element, CFEqual(x, e) { return [n] }
            for c in n.children { if let p = path(c) { return [n] + p } }
            return nil
        }
        func has(_ b: Block) -> Bool { b.pieces.contains { CFEqual($0.element, e) } }
        guard let path = path(root) else { return nil }
        for holder in path.reversed() {
            // Chat apps put a heading nobody can see on each message.
            let message = first(holder) { $0.role == "AXHeading" && $0.frame.width <= 4 } != nil
            guard message || holder === root || holder.role == "AXWebArea" || holder.subrole == "AXLandmarkMain" || holder.desc == "Conversation" else { continue }
            let all = blocks(holder).map(\.block)
            guard let at = all.firstIndex(where: has) else { return nil }
            return message && holder.desc != "Conversation" ? all : Array(all[at...])
        }
        return nil
    }
}
