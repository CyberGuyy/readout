// Works out when each word is said, so the window can mark it.
import Foundation

package enum Match {
    /// Words as separated by spaces, with where each starts.
    package static func words(_ s: String) -> [(text: Substring, range: Range<String.Index>)] {
        s.split(whereSeparator: \.isWhitespace).map { ($0, $0.startIndex..<$0.endIndex) }
    }
    private static func bare(_ s: some StringProtocol) -> String { String(s.lowercased().unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil }) }

    /// For each word in `a`, its partner in `b`: the best in-order pairing, since cleaning up text
    /// for speech drops, adds and shortens words ("/Users/x/main.swift" is said as "main.swift").
    package static func pair(_ a: [Substring], _ b: [Substring]) -> [Int?] {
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
}

package enum Timing {
    /// Start of each word in seconds, judged by length and punctuation, for voices that don't report it.
    package static func guess(_ text: String, _ seconds: Double) -> [Double] {
        var at = 0.0, starts: [Double] = []
        for w in Match.words(text) {
            starts.append(at)
            at += Double(w.text.count) + 1 + (".!?:".contains(w.text.last!) ? 5 : ",;".contains(w.text.last!) ? 2 : 0)
        }
        return starts.map { $0 / max(at, 1) * seconds }
    }

    /// Carries timings from the words as spoken ("ninety nine percent") back to the words as written ("99%").
    package static func carry(_ written: String, _ spoken: String, _ times: [Double]) -> [Double]? {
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
    /// `partly`: more letters are on the way, so give the words that have begun so far.
    package static func letters(_ text: String, _ characters: [String], _ starts: [Double], partly: Bool = false) -> [Double]? {
        let so = characters.joined()
        guard characters.count == starts.count, partly ? text.unicodeScalars.starts(with: so.unicodeScalars) : so == text else { return nil }
        var at: [Double] = []
        for (c, s) in zip(characters, starts) { at += Array(repeating: s, count: c.unicodeScalars.count) }
        return Match.words(text).map { text.unicodeScalars.distance(from: text.startIndex, to: $0.range.lowerBound) }.filter { $0 < at.count }.map { at[$0] }
    }

    /// Kokoro reports how long each sound lasts. Sounds are grouped into words by the gaps between them.
    package static func sounds(_ text: String, normalized: String?, ids: [Int32], durations: [Int32], seconds: Double) -> [Double]? {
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
