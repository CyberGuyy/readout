// Turns written text into something that sounds right out loud, and cuts it into short clips.
import Foundation
import NaturalLanguage

/// Something to say in one go, which entry it belongs to (Dive Radio's window), and the silence after it in seconds.
/// Its lines are the paragraphs, headings and list items it covers; `stops` are the words they start at.
package struct Passage: Equatable {
    package var text: String, tag: UUID?, pause: Double
    package init(_ text: String, tag: UUID? = nil, pause: Double = 0) { self.text = text; self.tag = tag; self.pause = pause }
    package var stops: [Int] {
        var at = 0
        return text.split(separator: "\n").map { line in defer { at += Match.words(String(line)).count }; return at }
    }
}

package enum Kind { case heading, text, item, code, picture }

package enum Script {
    /// A voice only keeps its tone within one passage, so each holds several lines: about forty seconds of sound.
    /// Much longer, and stopping early would waste more of a paid voice.
    package static let usual = 600

    /// Joins lines into passages. A heading, or "Here's what changed:", always goes with what it introduces.
    package static func gather(_ lines: [(text: String, kind: Kind)], tag: UUID? = nil) -> [Passage] {
        var out: [Passage] = [], cur: [String] = [], size = 0
        func close(_ pause: Double) {
            if !cur.isEmpty { out.append(Passage(cur.joined(separator: "\n"), tag: tag, pause: pause)) }
            cur = []; size = 0
        }
        for (i, l) in lines.enumerated() {
            let opens = l.kind == .heading, after = opens || l.text.hasSuffix(":"), next = after && i + 1 < lines.count ? lines[i + 1].text.count : 0
            if size + l.text.count + next > usual || (opens && size > usual / 2) { close(opens ? 0.5 : 0.3) }
            let parts = split(l.text, limit: usual)
            for p in parts.dropLast() { cur.append(p); close(0.05) }
            cur.append(parts.last!); size += parts.last!.count
        }
        close(0)
        return out
    }

    /// Plain typed text: each line gets its own breath.
    package static func passages(_ text: String, tag: UUID? = nil) -> [Passage] {
        gather(text.components(separatedBy: .newlines)
            .map { (spoken($0.replacingOccurrences(of: #"^\s*#+\s+"#, with: "", options: .regularExpression)), Kind.text) }
            .filter { $0.0.rangeOfCharacter(from: .alphanumerics) != nil }, tag: tag)
    }

    /// Words for what the eye gets from the layout: a number over a section, a list, a picture.
    /// Given a whole page, since how a line is said depends on the lines around it. `from` says which blocks each line came from.
    package static func aloud(_ blocks: [(text: String, kind: Kind)]) -> [(text: String, kind: Kind, from: Range<Int>)] {
        var out: [(text: String, kind: Kind, from: Range<Int>)] = [], i = 0, picture = 0
        while i < blocks.count {
            let (text, kind) = blocks[i]
            var line = spoken(text, kind), end = i + 1
            switch kind {
            case .heading:
                picture = 0
                line = line.replacingOccurrences(of: #"^(\d{1,2})[.):]\s+(?=\S)"#, with: "Number $1: ", options: .regularExpression)
                // "The dot:" leads into its list. "The dot." would be a sentence about nothing.
                if line.hasSuffix("."), !line.contains(":"), !text.trimmed.hasSuffix("."), end < blocks.count, blocks[end].kind == .item { line = String(line.dropLast()) + ":" }
            case .picture:
                picture += 1
                let alone = picture == 1 && !blocks[end...].prefix { $0.kind != .heading }.contains { $0.kind == .picture }
                line = (alone ? "Image" : "Image \(picture)") + (line.isEmpty ? "." : ": " + line)
            case .item where short(text):
                // "Apples, pears and plums" rather than three sentences of one word each.
                while end < blocks.count, blocks[end].kind == .item, short(blocks[end].text) { end += 1 }
                if end - i > 1 {
                    let all = blocks[i..<end].map { clean($0.text) }, before = (i > 0 ? blocks[i - 1].text : "").lowercased()
                    let choice = before.range(of: #"\b(or|either|one of|any of|pick|choose|which|options?)\b|\?"#, options: .regularExpression) != nil
                    line = choice ? all.joined(separator: ", ") + "." : all.dropLast().joined(separator: ", ") + " and " + all.last! + "."
                }
            default: break
            }
            out.append((line, kind, i..<end)); i = end
        }
        return out.filter { $0.text.rangeOfCharacter(from: .alphanumerics) != nil }
    }
    private static func short(_ item: String) -> Bool {
        item.count <= 32 && item.split(separator: " ").count <= 5 && item.range(of: #"[.,:;!?]|^\s*\d+[.)]|\band\b"#, options: .regularExpression) == nil
    }

    package static func spoken(_ text: String, _ kind: Kind = .text) -> String {
        if kind == .code {
            let lines = text.components(separatedBy: .newlines).filter { !$0.trimmed.isEmpty }.count
            if lines > 2 || text.count > 90 { return lines > 2 ? "There's a \(lines)-line code block here." : "There's a line of code here." }
        }
        var s = clean(text)
        // A quote that ends in "?" has ended already. Voices stumble over "?."
        if let end = s.last(where: { !")\"'”’".contains($0) }), !".?!…".contains(end), let last = s.last, last.isLetter || last.isNumber || ")\"'”’%".contains(last) { s += "." }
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
        var out: [String] = [], cur = ""
        for sentence in sentences(s).flatMap({ breaths($0, limit) }) {
            if !cur.isEmpty, cur.count + sentence.count > limit { out.append(cur); cur = "" }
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
