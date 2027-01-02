// What's being read: the words to say, and where each one sits on screen.
import Foundation
import VoiceCore

struct Narration {
    var passages: [Passage] = []
    var spots: [[Spot?]] = []
    static let maxCharacters = 20_000

    init() {}
    init(_ blocks: [Block]) {
        let blocks = blocks.filter { !Self.isTimestamp($0.text) }
        var lines: [(text: String, kind: Kind)] = [], places: [Spot?] = [], total = 0
        for l in Script.aloud(blocks.map { ($0.text, $0.kind) }) {
            total += l.text.count
            if total > Self.maxCharacters { lines.append(("That's as far as I read in one go.", .text)); break }
            lines.append((l.text, l.kind)); places += Match.spots(l.text, blocks[l.from].flatMap(\.pieces))
        }
        passages = Script.gather(lines)
        var rest = places[...]
        spots = passages.map { p in let mine = rest.prefix(Match.words(p.text).count); rest = rest.dropFirst(mine.count); return Array(mine) }
    }

    /// When a message was sent, which chat apps put under it: "14:02", "yesterday at 0:48", "1/3 2:02 PM".
    static func isTimestamp(_ s: String) -> Bool {
        s.range(of: #"^\s*((today|yesterday)(,|\s+at)?\s+|\d{1,4}[/.\-]\s?\d{1,2}([/.\-]\s?\d{2,4}|\.)?,?\s+)?\d{1,2}:\d{2}(:\d{2})?(\s?[ap]\.?m\.?)?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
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
