// Works out what on screen is worth reading: selected text first, then the agent's latest finished reply
// (plus any question it is asking). Only a window that isn't a chat gets its main text read, or OCR as a last resort.
import AppKit
import ApplicationServices
import ScreenCaptureKit
import Vision
import VoiceCore

struct Block: Equatable {
    var kind: Kind
    var text: String
    var pieces: [Piece] = []   // where the text came from on screen, for following along
    static func == (a: Block, b: Block) -> Bool { a.kind == b.kind && a.text == b.text }
}

/// Some text on screen, or with no text, a whole thing such as a picture.
struct Piece { let element: AXUIElement; let text: String }

final class Node {
    var role = "", subrole = "", value = "", title = "", desc = "", kind = ""   // kind: what the app calls it, such as "figure"
    var frame = CGRect.zero
    var children: [Node] = []
    var element: AXUIElement?
    var unread = false   // a long list that was skipped, see AX.tree
    init(role: String, subrole: String = "", value: String = "", title: String = "", desc: String = "", kind: String = "",
         frame: CGRect = CGRect(x: 0, y: 0, width: 600, height: 20), children: [Node] = []) {
        self.role = role; self.subrole = subrole; self.value = value; self.title = title; self.desc = desc; self.kind = kind
        self.frame = frame; self.children = children
    }
}

enum ReadError: LocalizedError {
    case needsAccessibility, needsScreenRecording, noWindow, nothingFound, noReply
    var errorDescription: String? {
        switch self {
        case .needsAccessibility: "Turn on Accessibility for Readout, so it can see the text on screen."
        case .needsScreenRecording: "This app hides its text. Turn on Screen Recording for Readout to read it."
        case .noWindow: "There's no window in front to read."
        case .nothingFound: "I couldn't find anything to read here. Select some text and try again."
        case .noReply: "There's no finished reply here yet."
        }
    }
}

// MARK: - Reading the accessibility tree

enum AX {
    static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = attr(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static let names = ["AXRole", "AXSubrole", "AXValue", "AXTitle", "AXDescription",
                                "AXPosition", "AXSize", "AXChildren", "AXRoleDescription"] as CFArray

    private static let lists: Set<String> = ["AXTable", "AXOutline", "AXList"]

    /// Lists outside web pages are skipped: reading the list of notes beside a note took a second, and it's rarely
    /// what's wanted. `finish` reads them after all.
    static func tree(_ root: AXUIElement, deadline: Date) -> Node { build(root, 0, web: false, skipping: true, deadline) }
    static func finish(_ n: Node, deadline: Date) {
        if n.unread, let e = n.element { n.children = build(e, 0, web: false, skipping: false, deadline).children; n.unread = false }
        else { n.children.forEach { finish($0, deadline: deadline) } }
    }
    static func skipped(_ n: Node) -> Bool { n.unread || n.children.contains(where: skipped) }

    private static func build(_ root: AXUIElement, _ depth: Int, web: Bool, skipping: Bool, _ deadline: Date) -> Node {
        var budget = 12_000
        func build(_ e: AXUIElement, _ depth: Int, _ web: Bool) -> Node {
            budget -= 1
            let n = Node(role: ""); n.element = e; n.frame = .zero
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e, names, [], &raw) == .success,
                  let v = raw as? [AnyObject], v.count == 9 else { return n }
            n.role = v[0] as? String ?? ""
            n.subrole = v[1] as? String ?? ""
            n.value = v[2] as? String ?? ""
            n.title = v[3] as? String ?? ""
            n.desc = v[4] as? String ?? ""
            n.kind = v[8] as? String ?? ""
            var p = CGPoint.zero, s = CGSize.zero
            if CFGetTypeID(v[5]) == AXValueGetTypeID() { AXValueGetValue(v[5] as! AXValue, .cgPoint, &p) }
            if CFGetTypeID(v[6]) == AXValueGetTypeID() { AXValueGetValue(v[6] as! AXValue, .cgSize, &s) }
            n.frame = CGRect(origin: p, size: s)
            if Pick.neverDescend.contains(n.role) || Pick.chrome.contains(n.subrole) || depth > 120 { return n }
            if skipping, !web, lists.contains(n.role) { n.unread = true; return n }
            for c in v[7] as? [AXUIElement] ?? [] where budget > 0 && Date() < deadline {
                n.children.append(build(c, depth + 1, web || n.role == "AXWebArea"))
            }
            return n
        }
        return build(root, depth, web)
    }

    /// In a chat, text selected in the message box is something being written, not something to hear.
    static func selection(app: AXUIElement, tree: Node, chat: Bool = false) -> String? {
        if let f = element(app, "AXFocusedUIElement"), let s = attr(f, "AXSelectedText") as? String, s.trimmed.count > 1 {
            return chat && ["AXTextArea", "AXTextField", "AXComboBox"].contains(attr(f, "AXRole") as? String) ? nil : s
        }
        guard let web = Pick.first(tree, where: { $0.role == "AXWebArea" })?.element,
              let range = attr(web, "AXSelectedTextMarkerRange") else { return nil }
        var out: AnyObject?
        guard AXUIElementCopyParameterizedAttributeValue(web, "AXStringForTextMarkerRange" as CFString, range, &out) == .success,
              let s = out as? String, s.trimmed.count > 1 else { return nil }
        return s
    }

    /// The part of a big native text view (a terminal, a note) from the first visible line onward.
    static func visibleText(_ n: Node) -> String {
        guard let e = n.element, let r = attr(e, "AXVisibleCharacterRange"), CFGetTypeID(r) == AXValueGetTypeID() else { return n.value }
        var range = CFRange()
        AXValueGetValue(r as! AXValue, .cfRange, &range)
        let s = n.value as NSString
        guard range.location >= 0, range.location < s.length, range.length > 0 else { return n.value }
        return s.substring(from: range.location)
    }
}

// MARK: - Choosing what matters

enum Pick {
    static let neverDescend: Set<String> = ["AXMenuBar", "AXMenu", "AXToolbar", "AXScrollBar", "AXTextField", "AXTextArea", "AXComboBox", "AXColumn"]
    static let chrome: Set<String> = ["AXLandmarkNavigation", "AXLandmarkBanner", "AXLandmarkContentInfo",
                                      "AXLandmarkComplementary", "AXLandmarkSearch", "AXApplicationStatus",
                                      "AXCloseButton", "AXMinimizeButton", "AXFullScreenButton"]
    static let controls: Set<String> = ["AXButton", "AXPopUpButton", "AXMenuButton", "AXCheckBox", "AXRadioButton",
                                        "AXSlider", "AXImage", "AXTabGroup", "AXDisclosureTriangle"]
    static let agents: Set<String> = ["t3 code", "claude", "claude code", "chatgpt", "codex", "grok", "grok bot", "gemini", "assistant", "cursor"]

    /// Buttons T3 Code puts under a finished reply, and not under the notes an agent writes while it works.
    static let replyActions: Set<String> = ["Reply to this response", "Fork from this response", "Copy message"]
    static func isToolCalls(_ n: Node) -> Bool { n.subrole == "AXLandmarkRegion" && ["Activity", "Tool calls"].contains(n.desc) }

    static func first(_ n: Node, where ok: (Node) -> Bool) -> Node? {
        if ok(n) { return n }
        for c in n.children { if let f = first(c, where: ok) { return f } }
        return nil
    }

    /// A chat's message box, which floats over the end of the chat.
    static func composer(_ root: Node) -> AXUIElement? { first(root) { $0.role == "AXTextArea" && $0.frame.minY > root.frame.midY }?.element }

    static func rawText(_ n: Node) -> String {
        if n.role == "AXStaticText" { return n.value.isEmpty ? n.desc : n.value }
        if n.role == "AXListMarker" { return n.value.isEmpty ? n.title : n.value }
        if n.children.isEmpty { return n.role == "AXHeading" || n.role == "AXLink" ? n.title : "" }
        return n.children.map(rawText).joined()
    }

    static func pieces(_ n: Node) -> [Piece] {
        if n.role == "AXStaticText" { return n.element.map { n.value.isEmpty ? [] : [Piece(element: $0, text: n.value)] } ?? [] }
        return n.children.flatMap(pieces)
    }

    /// What to call a picture, if this is one: its caption, or the description it came with. Nil for icons and everything else.
    /// Width decides, since a picture that's scrolled away is reported as one point high.
    static func picture(_ n: Node) -> String? {
        func named(_ s: String) -> String { s.range(of: #"^\S+\.\w{2,5}$|^(image|img|photo|picture|screenshot)?[\s\d_\-]*$"#, options: [.regularExpression, .caseInsensitive]) == nil ? s.trimmed : "" }
        if n.role == "AXImage" || n.kind == "graphic" {
            let name = named(n.desc.isEmpty ? n.title : n.desc)
            return n.frame.width >= (name.isEmpty ? 200 : 90) ? name : nil
        }
        if n.role == "AXButton" { return first(n) { $0.role == "AXImage" && $0.frame.width >= 90 }.flatMap(picture) }
        // A table or code with a caption is there to be read.
        guard n.kind == "figure", n.frame.width >= 90, first(n, where: { $0.role == "AXTable" || $0.subrole == "AXCodeStyleGroup" }) == nil else { return nil }
        func words(_ n: Node) -> Bool { isInline(n) || (n.role == "AXGroup" && !n.children.isEmpty && n.children.allSatisfy(isInline)) }
        let caption = n.children.count < 2 ? nil : [n.children.last!, n.children[0]].first(where: words)
        return caption.map { rawText($0).trimmed } ?? first(n) { $0 !== n && $0.role == "AXImage" }.flatMap(picture) ?? ""
    }

    private static func isInline(_ n: Node) -> Bool {
        if n.role == "AXStaticText" || n.role == "AXListMarker" { return true }
        if n.role == "AXLink" || n.subrole.hasSuffix("StyleGroup") { return n.children.allSatisfy(isInline) }
        return false
    }

    /// Flattens a subtree into paragraphs, headings, list items, code and spoken table rows.
    static func blocks(_ root: Node) -> [(block: Block, frame: CGRect)] {
        var out: [(Block, CGRect)] = []
        func add(_ kind: Kind, _ text: String, _ frame: CGRect, _ from: [Node]) {
            let t = text.trimmed
            if !t.isEmpty { out.append((Block(kind: kind, text: t, pieces: from.flatMap(pieces)), frame)) }
        }
        func walk(_ n: Node, _ inItem: Bool) {
            if let p = picture(n) { out.append((Block(kind: .picture, text: p, pieces: n.element.map { [Piece(element: $0, text: "")] } ?? []), n.frame)); return }
            if chrome.contains(n.subrole) || controls.contains(n.role) || neverDescend.contains(n.role) { return }
            if isToolCalls(n) { return }
            if n.role == "AXHeading" {
                if n.frame.width > 4 { add(.heading, rawText(n), n.frame, [n]) }
                return
            }
            if n.role == "AXTable" { table(n); return }
            if n.role == "AXStaticText" { add(inItem ? .item : .text, rawText(n), n.frame, [n]); return }
            if n.subrole == "AXCodeStyleGroup" { add(.code, rawText(n), n.frame, [n]); return }

            var run = "", marker = false, codeOnly = true, frame = CGRect.null, lastLine = CGRect.null, from: [Node] = []
            func flush() {
                // A line that's all bold is a heading, whatever the app calls it.
                let bold = !marker && !inItem && run.trimmed.count <= 80 && !".!?".contains(run.trimmed.last ?? ".") && from.allSatisfy { $0.subrole == "AXStrongStyleGroup" || rawText($0).trimmed.isEmpty }
                let kind: Kind = !run.trimmed.isEmpty && codeOnly ? .code : bold ? .heading : (marker || inItem ? .item : .text)
                if !frame.isNull { add(kind, run, frame, from) }
                run = ""; marker = false; codeOnly = true; frame = .null; from = []
            }
            let hasProse = n.children.contains { $0.role == "AXStaticText" }
            for c in n.children {
                // A file chip sitting inside a sentence is a button, but it is still part of the sentence.
                let chip = hasProse && c.role == "AXButton" && c.frame.height < 28 && !run.trimmed.isEmpty
                if isInline(c) || chip {
                    // Separate lines sitting side by side in the tree are separate thoughts, unless a sentence just wrapped.
                    if !frame.isNull, c.frame.minY >= lastLine.maxY - 1 {
                        let ended = run.trimmed.last.map { ".!?:…".contains($0) } ?? true
                        if ended || c.frame.minY - lastLine.maxY > lastLine.height * 0.8 { flush() } else if run.last?.isWhitespace == false { run += " " }
                    }
                    lastLine = c.frame
                    if c.role == "AXListMarker" { marker = true }
                    if c.subrole != "AXCodeStyleGroup", c.role != "AXListMarker", !rawText(c).trimmed.isEmpty { codeOnly = false }
                    run += rawText(c); from.append(c)
                    frame = frame.union(c.frame)
                } else {
                    flush()
                    walk(c, inItem || marker || n.role == "AXList")
                }
            }
            flush()
        }
        /// A tick or cross alone in a cell is the whole answer, so it has to be said.
        func cell(_ s: String) -> String {
            let bare = s.replacingOccurrences(of: "\u{FE0F}", with: "")
            return ["✅": "yes", "✔": "yes", "✓": "yes", "❌": "no", "✗": "no", "✘": "no", "✖": "no", "⚠": "warning", "—": "none", "–": "none", "-": "none"][bare] ?? s
        }
        func table(_ n: Node) {
            let rows = n.children.filter { $0.role == "AXRow" }
                .map { row in (row.children.map { cell(rawText($0).trimmed) }, row.frame, row) }.filter { !$0.0.isEmpty }
            guard let head = rows.first?.0, rows.count > 1 else {
                rows.forEach { add(.item, $0.0.joined(separator: ", "), $0.1, [$0.2]) }; return
            }
            // With a name over the first column, the top row says what the table is. Without one, it only makes sense beside the values.
            let named = !head[0].isEmpty
            if named { add(.heading, head.filter { !$0.isEmpty }.joined(separator: ", "), rows[0].1, [rows[0].2]) }
            for (cells, frame, row) in rows.dropFirst() {
                var line = cells[0]
                if cells.count == 2, named || head.count < 2 || head[1].isEmpty { line += ": " + cells[1] } else {
                    let rest = cells.indices.dropFirst().filter { !cells[$0].isEmpty }
                    // "Start: Before, 1.5 s; Now, 0.3 s." is one thought. Cells with more than a few words in them can't be.
                    let flat = !rest.contains { (cells[$0] + ($0 < head.count ? head[$0] : "")).count > 50 || cells[$0].range(of: #"[.,!?;](\s|$)"#, options: .regularExpression) != nil } && cells[0].last.map { !".!?:".contains($0) } ?? false
                    line += (flat ? ": " : ". ") + rest.map { (($0 < head.count && !head[$0].isEmpty) ? head[$0] + (flat ? ", " : ": ") : "") + cells[$0] }.joined(separator: flat ? "; " : ". ").replacingOccurrences(of: #"([.!?])\.(?= )"#, with: "$1", options: .regularExpression)
                }
                add(.item, line, frame, [row])
            }
        }
        walk(root, false)
        return out
    }

    // MARK: Agent conversations

    /// Chat apps label each message with a screen-reader-only heading ("You", "T3 Code", "ChatGPT said:").
    /// Nil when this isn't a chat; empty when it is one with no finished reply to read.
    static func conversation(_ root: Node) -> [Block]? {
        struct Marker { let node: Node; let path: [Node]; let name: String; var finished = false, pages: [Node] = [] }
        var markers: [Marker] = [], labelled = false, pages: [Node] = []
        func find(_ n: Node, _ path: [Node]) {
            if n.desc == "Conversation" { labelled = true }
            // A page the agent made for this reply (charts, drawings). T3 Code shows it in the chat, above the reply.
            if n.role == "AXWebArea", labelled, path.contains(where: { $0.desc == "Conversation" }) { pages.append(n); return }
            if n.role == "AXHeading" {
                // Some apps put the start of the message in the label too: "Claude responded: Here's the…"
                let text = rawText(n).trimmed.lowercased(), said = text.range(of: #"\s+(said|responded)\b"#, options: .regularExpression)
                let name = said.map { String(text[..<$0.lowerBound]) } ?? text.replacingOccurrences(of: #":$"#, with: "", options: .regularExpression)
                if !name.isEmpty, n.frame.width <= 4 || (said != nil && (name == "you" || agents.contains(name))) {
                    markers.append(Marker(node: n, path: path, name: name))
                    if name == "you" { pages = [] }
                }
                return
            }
            if n.role == "AXButton", replyActions.contains(n.desc), !markers.isEmpty, !markers[markers.count - 1].finished { markers[markers.count - 1].finished = true; markers[markers.count - 1].pages = pages; pages = [] }
            for c in n.children { find(c, path + [n]) }
        }
        find(root, [])
        let known = markers.contains { agents.contains($0.name) }
        guard labelled || known || markers.contains(where: { $0.name == "you" }) else { return nil }

        let marked = Set(markers.map { ObjectIdentifier($0.node) })
        func count(_ n: Node) -> Int { (marked.contains(ObjectIdentifier(n)) ? 1 : 0) + n.children.reduce(0) { $0 + count($1) } }

        var replies: [(blocks: [Block], shown: CGFloat, at: Int)] = []
        for (i, m) in markers.enumerated() where known ? agents.contains(m.name) : m.name != "you" {
            let t3 = m.name == "t3 code"
            if t3, !m.finished { continue }
            var body: [(block: Block, frame: CGRect)] = []
            // T3 Code keeps the label inside the message. Further out are the tool calls around it.
            for holder in m.path.reversed().prefix(t3 ? 1 : .max) {
                if count(holder) > 1 || holder.desc == "Conversation" { break }
                body = blocks(holder)
                if !body.isEmpty { break }
            }
            if body.isEmpty { continue }
            body = m.pages.flatMap(blocks) + body
            // Off-screen parts are reported one point high or less, so this measures only what can be seen.
            let shown = body.reduce(CGFloat(0)) { $0 + ($1.frame.width > 4 && $1.frame.height > 4 ? $1.frame.height : 0) }
            replies.append((body.map(\.block), shown, i))
        }
        let ask = question(root)
        guard let newest = replies.last else { return ask }
        guard let last = replies.last(where: { $0.shown > 0 }) else {
            // Nothing finished in view. The newest reply will do, unless something has been asked since.
            return newest.at == markers.count - 1 ? newest.blocks + ask : ask
        }
        // Scrolled back through the chat, the message filling the window is the one being looked at.
        let biggest = replies.max { $0.shown < $1.shown }!
        return (last.at != newest.at && biggest.shown > root.frame.height * 0.45 ? biggest : last).blocks + ask
    }

    /// An agent's multiple-choice question: a line of text followed by at least two wide, clickable options.
    static func question(_ root: Node) -> [Block] {
        var result: [Block] = []
        func isOption(_ n: Node) -> Bool {
            ["AXButton", "AXCheckBox", "AXRadioButton"].contains(n.role) && n.frame.width > 280 && n.frame.height > 20 && !optionParts(n).isEmpty
        }
        func optionParts(_ n: Node) -> [String] {
            func texts(_ n: Node) -> [String] { n.role == "AXStaticText" ? [n.value.trimmed] : n.children.flatMap(texts) }
            return texts(n).filter { !$0.isEmpty && $0.range(of: #"^(⌥|Alt\+)?\d$"#, options: .regularExpression) == nil }
        }
        func options(_ n: Node) -> [Node] { isOption(n) ? [n] : n.children.flatMap(options) }
        func search(_ n: Node) {
            guard result.isEmpty, !chrome.contains(n.subrole), !isToolCalls(n) else { return }
            for c in n.children { search(c) }
            guard result.isEmpty else { return }
            let opts = options(n)
            guard opts.count >= 2, first(n, where: { $0.title.contains("question and its options") }) != nil
                    || n.role == "AXRadioGroup" else { return }
            let ask = blocks(n).map(\.block).filter { $0.text.count > 3 && !$0.text.hasPrefix("Ask anything") }
            guard !ask.isEmpty else { return }
            let choices = opts.filter { !$0.title.contains("question and its options") }
            guard choices.count >= 2 else { return }
            result = [Block(kind: .heading, text: "It's asking you a question")] + ask.map { Block(kind: .text, text: $0.text, pieces: $0.pieces) }
            for (i, o) in choices.enumerated() {
                result.append(Block(kind: .item, text: "Option \(i + 1): " + optionParts(o).joined(separator: ". "), pieces: pieces(o)))
            }
        }
        search(root)
        return result
    }

    // MARK: Any other window

    /// Follows the branch holding most of the visible prose, so sidebars and toolbars drop out,
    /// then reads from the first line in view.
    static func mainText(_ root: Node) -> [Block]? {
        let window = root.frame
        func seen(_ f: CGRect) -> Bool { f.height > 1 && f.width > 4 && f.intersects(window) }
        func weight(_ n: Node) -> Int { blocks(n).reduce(0) { $0 + (seen($1.frame) ? max(0, $1.block.text.count - 15) : 0) } }
        var node = first(root) { $0.subrole == "AXLandmarkMain" } ?? root
        var total = weight(node)
        if total == 0 { node = root; total = weight(root) }
        let goal = total
        guard goal > 0 else { return nil }
        while let next = node.children.map({ ($0, weight($0)) }).max(by: { $0.1 < $1.1 }), Double(next.1) >= Double(goal) * 0.6,
              next.0.role != "AXStaticText", next.0.role != "AXHeading" { node = next.0 }
        let all = blocks(node)
        guard let start = all.firstIndex(where: { seen($0.frame) }) else { return nil }
        return all[start...].map(\.block)
    }

    static func largeTextArea(_ root: Node) -> [Block]? {
        var best: Node?
        func find(_ n: Node) {
            if n.role == "AXWebArea" { return }
            if n.role == "AXTextArea", n.value.trimmed.count > 1, n.frame.width * n.frame.height > (best.map { $0.frame.width * $0.frame.height } ?? 0) { best = n }
            n.children.forEach(find)
        }
        find(root)
        guard let best, best.frame.width * best.frame.height > root.frame.width * root.frame.height * 0.3 else { return nil }
        return plain(AX.visibleText(best))
    }

    static func plain(_ s: String) -> [Block] {
        var out: [Block] = [], code: [String]? = nil, para: [String] = []
        func flush() { if !para.isEmpty { out.append(Block(kind: .text, text: para.joined(separator: " "))); para = [] } }
        for line in s.components(separatedBy: .newlines) {
            let t = line.trimmed
            if t.hasPrefix("```") {
                if let c = code { out.append(Block(kind: .code, text: c.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
            } else if code != nil { code!.append(line)
            } else if t.isEmpty { flush()
            } else if t.range(of: #"^(#{1,6}|[-*•⏺]|\d+[.)])\s"#, options: .regularExpression) != nil {
                flush()
                out.append(Block(kind: t.hasPrefix("#") ? .heading : .item, text: t.replacingOccurrences(of: #"^(#{1,6}|[-*•⏺])\s+"#, with: "", options: .regularExpression)))
            } else { para.append(t) }
        }
        flush()
        if let c = code { out.append(Block(kind: .code, text: c.joined(separator: "\n"))) }
        return out
    }
}

// MARK: - OCR fallback

enum OCR {
    static func read(pid: pid_t, frame: CGRect?) async throws -> [Block] {
        guard CGPreflightScreenCaptureAccess() else { throw ReadError.needsScreenRecording }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let mine = content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.height > 80 }
        guard let win = mine.first(where: { frame != nil && abs($0.frame.minX - frame!.minX) < 3 && abs($0.frame.width - frame!.width) < 3 })
                ?? mine.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { throw ReadError.noWindow }
        let config = SCStreamConfiguration()
        config.width = Int(win.frame.width * 2); config.height = Int(win.frame.height * 2); config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: win), configuration: config)
        let size = win.frame.size
        let lines = try recognise(image).compactMap { o -> (String, CGRect)? in
            guard let t = o.topCandidates(1).first, t.confidence > 0.3 else { return nil }
            let b = o.boundingBox
            return (t.string, CGRect(x: b.minX * size.width, y: (1 - b.maxY) * size.height, width: b.width * size.width, height: b.height * size.height))
        }
        return mainColumn(lines)
    }

    static func recognise(_ image: CGImage) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results ?? []
    }

    /// Joins lines into paragraphs, then keeps the column around the longest paragraph.
    static func mainColumn(_ lines: [(String, CGRect)]) -> [Block] {
        var paras: [(text: String, frame: CGRect, last: CGRect)] = []
        for (t, r) in lines.sorted(by: { $0.1.minY < $1.1.minY }) {
            if let i = paras.lastIndex(where: { abs($0.last.minX - r.minX) < r.height * 1.5 && r.minY - $0.last.maxY < r.height * 0.8
                && r.minY > $0.last.minY && abs($0.last.height - r.height) < r.height * 0.5 }) {
                paras[i].text += " " + t; paras[i].frame = paras[i].frame.union(r); paras[i].last = r
            } else { paras.append((t, r, r)) }
        }
        guard let main = paras.max(by: { $0.text.count < $1.text.count }), main.text.count > 15 else { return [] }
        return paras.filter { p in
            let overlap = min(p.frame.maxX, main.frame.maxX) - max(p.frame.minX, main.frame.minX)
            return overlap >= p.frame.width * 0.5 && p.text.count > 2
        }.sorted { $0.frame.minY < $1.frame.minY }.map { Block(kind: .text, text: $0.text) }
    }
}

// MARK: - Entry point

struct Capture { var blocks: [Block]; var source: String; var composer: AXUIElement? }

func capture(app: NSRunningApplication) async throws -> Capture {
    guard AXIsProcessTrusted() else { throw ReadError.needsAccessibility }
    return try await Task.detached(priority: .userInitiated) {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 2)
        func snapshot() -> Node? {
            guard let w = AX.element(ax, "AXFocusedWindow") ?? AX.element(ax, "AXMainWindow"),
                  AX.attr(w, "AXRole") as? String != "AXApplication" else { return nil }   // what a locked screen gives instead of a window
            return AX.tree(w, deadline: Date().addingTimeInterval(2.5))
        }
        func attempt(_ t: Node) throws -> Capture? {
            if AX.skipped(t) {
                // Selected text or one big text view settles it without the lists.
                if let s = AX.selection(app: ax, tree: t) { return Capture(blocks: Pick.plain(s), source: "selection") }
                if Pick.first(t, where: { $0.role == "AXWebArea" }) == nil, let b = Pick.largeTextArea(t) { return Capture(blocks: b, source: "text area") }
                AX.finish(t, deadline: Date().addingTimeInterval(2.5))
            }
            let chat = Pick.conversation(t)
            if let s = AX.selection(app: ax, tree: t, chat: chat != nil) { return Capture(blocks: Pick.plain(s), source: "selection") }
            // Anything else in a chat is tool calls or the message box, so there's no falling back to those.
            if let b = chat { if b.isEmpty { throw ReadError.noReply }; return Capture(blocks: b, source: "message", composer: Pick.composer(t)) }
            if let b = Pick.largeTextArea(t) { return Capture(blocks: b, source: "text area") }
            if let b = Pick.mainText(t), b.reduce(0, { $0 + $1.text.count }) > 40 { return Capture(blocks: b, source: "window") }
            return nil
        }
        if let t = snapshot(), let c = try attempt(t) { return c }
        // Electron apps and Chrome only build their text tree once asked.
        AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if app.bundleIdentifier?.hasPrefix("com.google.Chrome") == true {
            AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        var tree: Node?
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(350))
            tree = snapshot()
            if let t = tree, let c = try attempt(t) { return c }
            if let t = tree, Pick.first(t, where: { $0.role == "AXWebArea" }) == nil { break }
        }
        guard tree != nil else { throw ReadError.noWindow }
        let blocks = try await OCR.read(pid: app.processIdentifier, frame: tree?.frame)
        guard !blocks.isEmpty else { throw ReadError.nothingFound }
        return Capture(blocks: blocks, source: "picture of the window")
    }.value
}
