// What's being read: the words to say, and where each one sits on screen.
import Foundation
import VoiceCore

struct Narration {
    var passages: [Passage] = []
    var spots: [[Spot?]] = []
    static let maxCharacters = 20_000

    init() {}
    init(_ blocks: [Block]) {
        var total = 0
        for b in blocks {
            let line = Script.spoken(b.text, b.kind)
            guard line.rangeOfCharacter(from: .alphanumerics) != nil else { continue }
            if b.text.range(of: #"^\s*(\d{1,2}[/.]\d{1,2}([/.]\d{2,4})?,?\s+)?\d{1,2}:\d{2}(\s?[AaPp][Mm])?\s*$"#, options: .regularExpression) != nil { continue }   // message timestamps
            total += line.count
            if total > Self.maxCharacters { passages.append(Passage("That's as far as I read in one go.")); spots.append([]); break }
            var places = Match.spots(line, b.pieces)[...]
            if b.kind == .heading, !passages.isEmpty { passages[passages.count - 1].pause = 0.7 }   // a new section needs a clear break
            for piece in Script.split(line, limit: passages.isEmpty ? Script.opening : Script.usual) {
                let mine = places.prefix(Match.words(piece).count)
                places = places.dropFirst(mine.count)
                passages.append(Passage(piece, pause: 0.1)); spots.append(Array(mine))
            }
            // The layout is what tells a reader where one thought ends. A listener needs a silence there instead.
            passages[passages.count - 1].pause = switch b.kind { case .heading: 0.45; case .item: 0.3; case .text, .code: 0.4 }
        }
    }

    /// The sentence around a word, as places on screen. Nil when any of it can't be placed.
    func cue(_ index: Int, _ word: Int, paused: Bool) -> Cue? {
        guard passages.indices.contains(index), spots.indices.contains(index) else { return nil }
        var from = 0
        for s in Script.sentences(passages[index].text) {
            let n = Match.words(s).count
            if word < from + n {
                let mine = (from..<from + n).compactMap { $0 < spots[index].count ? spots[index][$0] : nil }
                return mine.count == n ? Cue(words: mine, at: word - from, paused: paused) : nil
            }
            from += n
        }
        return nil
    }
}

/// The two lines or so of text the player shows at once, and which word in them is being said.
struct Prompt: Equatable {
    var words: [String], at: Int, page: Int
    static let room = 88   // characters that fit on two lines

    init(_ text: String, word: Int) {
        var pages: [[String]] = []
        for s in Script.sentences(text) {
            // A long sentence is shown in even parts, so the last one isn't a single stray word.
            let all = Match.words(s).map { String($0.text) }, length = all.reduce(0) { $0 + $1.count + 1 }
            let share = Double(length) / (Double(length) / Double(Self.room)).rounded(.up)
            var part: [String] = [], size = 0, used = 0, parts = 1
            for w in all {
                if !part.isEmpty, Double(used + w.count / 2) > share * Double(parts) || size + w.count > Self.room { pages.append(part); part = []; size = 0; parts += 1 }
                part.append(w); size += w.count + 1; used += w.count + 1
            }
            if !part.isEmpty { pages.append(part) }
        }
        var left = max(0, word)
        for (i, p) in pages.enumerated() {
            if left < p.count { self.words = p; at = left; page = i; return }
            left -= p.count
        }
        words = pages.last ?? []; at = max(0, words.count - 1); page = max(0, pages.count - 1)
    }
}
