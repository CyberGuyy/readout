// Where a word is while its page scrolls. Chrome and the apps built on it, T3 Code among them, only say where their text
// is about twice a second, so a marker that waited for them would trail behind. Each time they do say it's exact, and in
// between the text moves by just what was scrolled. So scrolling moves the word here at once, and the app corrects it.
import Foundation

struct Drift {
    private(set) var y = 0.0                                 // where the word is now, counted from the top of the screen
    private var told = 0.0, toldAt = -Double.infinity        // where the app last said it was, and when that last changed
    private var began = -Double.infinity, last = -Double.infinity, step = 0.0, eased = false
    private var past: [(at: Double, y: Double)] = []         // the last few places, as what the app says is a moment old
    private var lowest: Double?, highest: Double?            // the ends of the page, once they've been run into

    /// The app's last word on it comes a little over half a second after the scrolling stops.
    func moving(_ now: Double) -> Bool { now - last < 0.7 }

    init(_ y: Double = 0) { self.y = y; told = y }

    /// Another word is being followed, this much further down the page.
    mutating func carry(_ by: Double) {
        y += by; told += by; lowest = lowest.map { $0 + by }; highest = highest.map { $0 + by }
        past = past.map { ($0.at, $0.y + by) }
    }

    /// `eased` is for a mouse wheel, where the page glides to its place instead of going with the finger.
    mutating func scroll(_ by: Double, eased: Bool = false, at now: Double) {
        if !moving(now) { began = now; past = [(now, y)] }
        last = now; step = by; self.eased = eased
        y = min(max(y + by, lowest ?? -.infinity), highest ?? .infinity)
        past.append((now, y)); forget(now)
    }

    mutating func report(_ said: Double, at now: Double) {
        let was = told, changed = abs(said - told) > 0.5
        if changed { told = said; toldAt = now }
        if let l = lowest, said < l - 1 { lowest = nil }
        if let h = highest, said > h + 1 { highest = nil }
        guard moving(now) else { y = said; return }
        if changed {
            forget(now)
            // As expected, but for a fraction of a point here and there.
            if let near = past.map({ said - $0.y }).min(by: { abs($0) < abs($1) }), abs(near) <= 2 { y += near; past = past.map { ($0.at, $0.y + near) }; return }
            if eased, (said - was) * (y - said) > 0 { return }              // on its way there
            settle(said, now)
        } else if abs(y - said) > 8, now - max(began, toldAt) > 0.6 { settle(said, now) }   // it would have said so by now, so it isn't moving
    }

    private mutating func settle(_ said: Double, _ now: Double) {
        // Short of where scrolling should have taken it: that's the end of the page.
        if step < 0, said > y + 8 { lowest = said } else if step > 0, said < y - 8 { highest = said }
        y = said; past = [(now, said)]
    }
    private mutating func forget(_ now: Double) { while past.count > 1, past[1].at < now - 0.05 { past.removeFirst() } }
}
