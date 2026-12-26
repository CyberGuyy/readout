// Turns what's on screen into something that sounds right out loud, and cuts it into short clips.
import Foundation
import NaturalLanguage

/// Something to say in one go, with the place on screen of each word in it.
struct Passage { var text: String; var spots: [Spot?] = []; var pause = 0.0 }   // the pause comes after it, in seconds

enum Script {
    static let maxCharacters = 20_000

    static func clips(_ blocks: [Block]) -> [String] { passages(blocks).map(\.text) }

    static func passages(_ blocks: [Block]) -> [Passage] {
        var out: [Passage] = [], total = 0
        for b in blocks {
            let line = spoken(b)
            guard line.rangeOfCharacter(from: .alphanumerics) != nil else { continue }
            if b.text.range(of: #"^\s*\d{1,2}:\d{2}(\s?[AaPp][Mm])?\s*$"#, options: .regularExpression) != nil { continue }   // message timestamps
            total += line.count
            if total > maxCharacters { out.append(Passage(text: "That's as far as I read in one go.")); break }
            var spots = Match.spots(line, b.pieces)[...]
            if b.kind == .heading, !out.isEmpty { out[out.count - 1].pause = 0.7 }   // a new section needs a clear break
            for piece in split(line, limit: out.isEmpty ? 160 : 360) {
                let mine = spots.prefix(Match.words(piece).count)
                spots = spots.dropFirst(mine.count)
                out.append(Passage(text: piece, spots: Array(mine), pause: 0.1))
            }
            // The layout is what tells a reader where one thought ends. A listener needs a silence there instead.
            out[out.count - 1].pause = switch b.kind { case .heading: 0.45; case .item: 0.3; case .text, .code: 0.4 }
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
