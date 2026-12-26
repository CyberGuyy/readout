// Turns what's on screen into something that sounds right out loud, and cuts it into short clips.
import Foundation
import NaturalLanguage

struct Block { enum Kind { case heading, text, item, code }; var kind: Kind = .text; var text: String }

/// Something to say in one go, which entry in the window it belongs to, and the silence after it in seconds.
struct Passage { var text: String; var tag: UUID?; var pause = 0.35 }

enum Script {
    /// Each line gets its own breath. The first clip is short, so the voice starts sooner.
    static func passages(_ text: String, tag: UUID? = nil) -> [Passage] {
        var out: [Passage] = []
        for l in text.components(separatedBy: .newlines) {
            let line = spoken(Block(text: l.replacingOccurrences(of: #"^\s*#+\s+"#, with: "", options: .regularExpression)))
            guard line.rangeOfCharacter(from: .alphanumerics) != nil else { continue }
            for piece in split(line, limit: out.isEmpty ? 160 : 360) { out.append(Passage(text: piece, tag: tag, pause: 0.1)) }
            out[out.count - 1].pause = 0.35
        }
        return out
    }

    static func spoken(_ b: Block) -> String {
        if b.kind == .code {
            let lines = b.text.components(separatedBy: .newlines).filter { !$0.trimmed.isEmpty }.count
            if lines > 2 || b.text.count > 90 { return lines > 2 ? "There's a \(lines)-line code block here." : "There's a line of code here." }
        }
        var s = clean(b.text)
        if let last = s.last, last.isLetter || last.isNumber || ")\"'”’%".contains(last) { s += "." }
        return s
    }

    static func clean(_ text: String) -> String {
        var s = text
        func sub(_ pattern: String, _ with: String) { s = s.replacingOccurrences(of: pattern, with: with, options: .regularExpression) }
        sub(#"^\s*[•◦▪‣·\-*]\s+"#, "")
        // Links, paths and IDs: say what they are, not every character.
        sub(#"\[([^\]\n]+)\]\((?:[^)\s]+)\)"#, "$1")
        sub(#"https?://(?:www\.)?([^/\s)>\]]+)[^\s)>\]]*[^\s)>\].,;:!?]"#, "a link to $1")
        sub(#"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F-]{18,}\b"#, "an ID")
        sub(#"\b(?=[0-9a-f]*\d)(?=[0-9a-f]*[a-f])[0-9a-f]{12,}\b"#, "an ID")
        sub(#"(?<![\w/])~/([\w.@%+\-]*\w)/?(?![\w/])"#, "$1")
        sub(#"(?<=\s)>\s?(?=[\d$])"#, "over "); sub(#"(?<=\s)<\s?(?=[\d$])"#, "under ")
        sub(#"(?<![\w/])(?:~|\.{1,2})?/(?:[\w.@%+\-]+/)+([\w.@%+\-]*\w)/?"#, "$1")
        sub(#"(\w\.[A-Za-z]{1,5}):(\d+)(?:[:\-]\d+)?\b"#, "$1 line $2")
        // Symbols
        sub(#"\s*(?:→|⇒|->|=>)\s*"#, " to ")
        sub(#"(\d)\s?[×x](?=\s|$|[.,;:)])"#, "$1 times")
        sub(#"(\d)\s?[×x]\s?(\d)"#, "$1 by $2")
        sub(#"(?<=^|\s|\()~(?=\d)"#, "about ")
        sub(#"(\d)\s?[–-]\s?(\d+)(?=\s?(?:%|[A-Za-z]))"#, "$1 to $2")
        sub(#"\s+[—–]\s+|—"#, ", ")
        sub(#"⌘"#, "Command "); sub(#"⌥"#, "Option "); sub(#"⇧"#, "Shift "); sub(#"⌃"#, "Control ")
        // Markdown leftovers, and characters the voice would treat as stage directions.
        sub(#"\*\*|__|`+"#, "")
        sub(#"(?<=\w)_(?=\w)"#, " ")
        sub(#"[\[\]<>{}|]"#, " ")
        s = String(s.unicodeScalars.filter { !($0.properties.isEmojiPresentation || $0.value == 0xFE0F || (0x2700...0x27BF).contains($0.value) || (0x25A0...0x25FF).contains($0.value)) }.map(Character.init))
        sub(#"[ \t\x{00A0}]+"#, " ")
        sub(#" ([.,;:!?])"#, "$1")
        return s.trimmed
    }

    static func sentences(_ s: String) -> [String] {
        let t = NLTokenizer(unit: .sentence); t.string = s
        return t.tokens(for: s.startIndex..<s.endIndex).map { String(s[$0]).trimmed }.filter { !$0.isEmpty }
    }

    static func split(_ s: String, limit: Int) -> [String] {
        if s.count <= limit { return [s] }
        var out: [String] = [], cur = "", room = limit
        for sentence in sentences(s) {
            if !cur.isEmpty, cur.count + sentence.count > room { out.append(cur); cur = ""; room = 360 }
            cur += (cur.isEmpty ? "" : " ") + sentence
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200B}\u{FFFC}\u{FEFF}"))) }
}
