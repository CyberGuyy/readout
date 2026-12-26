// Turns written text into something that sounds right out loud, and cuts it into short clips.
import Foundation
import NaturalLanguage

/// Something to say in one go, which entry it belongs to (Dive Radio's window), and the silence after it in seconds.
package struct Passage: Equatable {
    package var text: String, tag: UUID?, pause: Double
    package init(_ text: String, tag: UUID? = nil, pause: Double = 0) { self.text = text; self.tag = tag; self.pause = pause }
}

package enum Kind { case heading, text, item, code }

package enum Script {
    /// The first clip is short so the voice starts sooner; the rest are long enough to sound natural.
    package static let opening = 160, usual = 360

    /// Plain typed text: each line gets its own breath.
    package static func passages(_ text: String, tag: UUID? = nil) -> [Passage] {
        var out: [Passage] = []
        for l in text.components(separatedBy: .newlines) {
            let line = spoken(l.replacingOccurrences(of: #"^\s*#+\s+"#, with: "", options: .regularExpression))
            guard line.rangeOfCharacter(from: .alphanumerics) != nil else { continue }
            for piece in split(line, limit: out.isEmpty ? opening : usual) { out.append(Passage(piece, tag: tag, pause: 0.1)) }
            out[out.count - 1].pause = 0.35
        }
        return out
    }

    package static func spoken(_ text: String, _ kind: Kind = .text) -> String {
        if kind == .code {
            let lines = text.components(separatedBy: .newlines).filter { !$0.trimmed.isEmpty }.count
            if lines > 2 || text.count > 90 { return lines > 2 ? "There's a \(lines)-line code block here." : "There's a line of code here." }
        }
        var s = clean(text)
        if let last = s.last, last.isLetter || last.isNumber || ")\"'”’%".contains(last) { s += "." }
        return s
    }

    package static func clean(_ text: String) -> String {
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

    package static func sentences(_ s: String) -> [String] {
        let t = NLTokenizer(unit: .sentence); t.string = s
        return t.tokens(for: s.startIndex..<s.endIndex).map { String(s[$0]).trimmed }.filter { !$0.isEmpty }
    }

    package static func split(_ s: String, limit: Int) -> [String] {
        if s.count <= limit { return [s] }
        var out: [String] = [], cur = "", room = limit
        for sentence in sentences(s).flatMap({ breaths($0, usual) }) {
            if !cur.isEmpty, cur.count + sentence.count > room { out.append(cur); cur = ""; room = usual }
            cur += (cur.isEmpty ? "" : " ") + sentence
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// Text with no full stops in it (a transcript, a list run together) would be one endless clip that takes many
    /// seconds to start. Break it where a reader would breathe: at a comma if there's one late enough, or between words.
    static func breaths(_ s: String, _ limit: Int) -> [String] {
        var out: [String] = [], cur: [Substring] = [], length = 0
        for w in s.split(whereSeparator: \.isWhitespace) {
            if length + w.count > limit, !cur.isEmpty {
                let comma = cur.lastIndex { ",;:".contains($0.last!) }.map { $0 + 1 } ?? cur.count
                let cut = comma * 2 > cur.count ? comma : cur.count
                out.append(cur[..<cut].joined(separator: " ")); cur = Array(cur[cut...])
                length = cur.reduce(0) { $0 + $1.count + 1 }
            }
            cur.append(w); length += w.count + 1
        }
        if !cur.isEmpty { out.append(cur.joined(separator: " ")) }
        return out
    }
}

extension String {
    package var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200B}\u{FFFC}\u{FEFF}"))) }
}
