#if CHECKS
// `Readout --record <reply.md> <sound.wav>` reads a reply the way the app would, with the sound off, and saves what would
// have been heard. VOICE=<ElevenLabs id, or kokoro>, SPEED=1.5. With TAPE=<folder>, a second run costs nothing.
import AppKit
import Foundation
import VoiceCore

/// A reply's Markdown, laid out as the tree of elements a chat app would show it as.
func page(_ markdown: String) -> Node {
    var y = 0.0
    func text(_ s: String) -> Node {
        var kids: [Node] = [], rest = s[...]
        while let r = rest.range(of: #"\*\*[^*]+\*\*|`[^`]+`"#, options: .regularExpression) {
            if r.lowerBound > rest.startIndex { kids.append(Node(role: "AXStaticText", value: String(rest[..<r.lowerBound]))) }
            let inner = rest[r], code = inner.hasPrefix("`")
            kids.append(Node(role: "AXGroup", subrole: code ? "AXCodeStyleGroup" : "AXStrongStyleGroup", children: [Node(role: "AXStaticText", value: inner.trimmingCharacters(in: CharacterSet(charactersIn: "*`")))]))
            rest = rest[r.upperBound...]
        }
        if !rest.isEmpty { kids.append(Node(role: "AXStaticText", value: String(rest))) }
        func place(_ n: Node) { n.frame = CGRect(x: 0, y: y, width: 600, height: 20); n.element = AXUIElementCreateApplication(pid_t(50_000 + Int(y) * 50 + made)); made += 1; n.children.forEach(place) }
        var made = 0
        let g = Node(role: "AXGroup", children: kids); place(g); return g
    }
    var out: [Node] = [], list: Node?, table: Node?
    for raw in markdown.components(separatedBy: .newlines) {
        let l = raw.trimmed; y += 30
        if !l.hasPrefix("- ") && l.range(of: #"^\d+\. "#, options: .regularExpression) == nil { list = nil }
        if !l.hasPrefix("|") { table = nil }
        if l.isEmpty { continue }
        if l.hasPrefix("#") {
            let t = text(l.replacingOccurrences(of: #"^#+\s+"#, with: "", options: .regularExpression)); t.role = "AXHeading"; out.append(t)
        } else if let m = l.range(of: #"^(- |\d+\. )"#, options: .regularExpression) {
            if list == nil { list = Node(role: "AXList", subrole: "AXContentList"); out.append(list!) }
            let t = text(String(l[m.upperBound...])); t.children.insert(Node(role: "AXListMarker", value: l[m] == "- " ? "• " : String(l[m]), frame: t.frame), at: 0); list!.children.append(t)
        } else if l.hasPrefix("|") {
            if l.range(of: #"^[|\-: ]+$"#, options: .regularExpression) != nil, l.contains("-") { continue }
            if table == nil { table = Node(role: "AXTable"); out.append(table!) }
            let cells = l.dropFirst().dropLast().components(separatedBy: "|").map { c -> Node in let t = text(c.trimmed); t.role = "AXCell"; return t }
            table!.children.append(Node(role: "AXRow", frame: cells[0].frame, children: cells))
        } else if let m = l.range(of: #"^!\[[^\]]*\]"#, options: .regularExpression) {
            let i = Node(role: "AXImage", desc: String(l[m].dropFirst(2).dropLast()), frame: CGRect(x: 0, y: y, width: 500, height: 200)); i.element = AXUIElementCreateApplication(pid_t(49_000)); y += 200; out.append(i)
        } else { out.append(text(l)) }
    }
    return Node(role: "AXGroup", children: out)
}

/// `Readout --look <process number>`: what would be read from that app's window, and where the marker would go. Shows nothing.
func look(_ pid: pid_t) {
    let app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 2)
    guard let w = AX.element(app, "AXFocusedWindow") ?? (AX.attr(app, "AXWindows") as? [AXUIElement])?.first else { print("no window"); exit(1) }
    let t = Date(), tree = AX.tree(w, deadline: Date().addingTimeInterval(5)); print("tree in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
    let n = Narration(Pick.conversation(tree) ?? Pick.blocks(tree).map(\.block))
    for (i, p) in n.passages.enumerated() {
        print("--- \(i + 1), \(p.text.count) characters, then \(p.pause) s, stops \(p.stops)")
        for l in p.text.split(separator: "\n") { print("  " + l + "\n    says: " + Pronounce.text(String(l))) }
        let words = Match.words(p.text); var placed = 0, last: Spot?
        for (k, s) in n.spots[i].enumerated() {
            guard let s, let r = s.range == nil ? AX.frame(s.element) : Follower.bounds(s) else { print("    nowhere: \(words[k].text)"); continue }
            placed += 1; if s.range != nil || s == last { continue }; last = s
            func inside(_ e: AXUIElement) -> AXUIElement? { AX.attr(e, "AXRole") as? String == "AXStaticText" ? e : (AX.attr(e, "AXChildren") as? [AXUIElement] ?? []).lazy.compactMap(inside).first }
            let back = inside(s.element).flatMap { n.word(at: Spot(element: $0, range: NSRange(location: 0, length: 1))) }
            print("    \(words[k].text) \(k) is the picture at \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height)); pointing inside it gives \(back.map { "\($0.index):\($0.word)" } ?? "nothing")")
        }
        print("    \(placed) of \(words.count) words placed")
    }
    exit(0)
}

@MainActor func record(_ reply: String, to sound: String) {
    setvbuf(stdout, nil, _IONBF, 0)
    let env = ProcessInfo.processInfo.environment, key = env["VOICE"] ?? "iP95p4xoKVk53GoZ742B", speed = env["SPEED"].flatMap(Double.init) ?? 1.2
    let n = Narration(Pick.blocks(page((try? String(contentsOfFile: reply, encoding: .utf8)) ?? "")).map(\.block))
    for (i, p) in n.passages.enumerated() { print("\(i + 1). [\(p.pause)] \(p.text)\n   says: \(Pronounce.text(p.text))") }
    if env["DRY"] != nil { exit(0) }
    Floor.channel = "checks.\(getpid())"; TapeEleven.on()
    Task { @MainActor in
        let r = Reader(lingers: true, speed: speed); r.muted = true; r.speed = speed
        r.choose(key == "kokoro" ? .standard : Voice(engine: .eleven, key: key, name: key, note: "")); r.warmUp()
        if key == "kokoro" { _ = try? await Kokoro.shared.speak("Ready.", voice: Voice.standard.key, speed: 1) }
        try? await Task.sleep(for: .seconds(1)); try! r.record(to: URL(fileURLWithPath: sound))
        try? await Task.sleep(for: .seconds(0.5))
        let t = Date(); r.start(n.passages)
        var last = -1, started = Date.distantPast
        while r.state != .finished, Date().timeIntervalSince(t) < 400 {
            if r.started != started { started = r.started; print("clip \(r.index + 1) starts at \(started.timeIntervalSince(t))  \(r.notice ?? "")") }
            if r.index != last { last = r.index }
            try? await Task.sleep(for: .milliseconds(5))
        }
        print("done at \(Date().timeIntervalSince(t))  \(r.notice ?? "")"); try? await Task.sleep(for: .seconds(0.3)); exit(0)
    }
    RunLoop.main.run()
}
#endif
