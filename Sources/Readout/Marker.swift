// The five looks for following along, drawn the same way on screen and in the Settings previews.
import AppKit
import SwiftUI
import VoiceCore

enum MarkerStyle: String, CaseIterable, Identifiable {
    case box, underline, highlighter, sentence, spotlight
    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    var note: String {
        switch self {
        case .box: "A soft box on each word"
        case .underline: "A line glides under each word"
        case .highlighter: "Fills the sentence in as it's read"
        case .sentence: "Whole sentence tinted, word brighter"
        case .spotlight: "Everything else goes dim"
        }
    }
    static var chosen: MarkerStyle { UserDefaults.standard.string(forKey: "markerStyle").flatMap(MarkerStyle.init) ?? .box }
}

/// What to draw, in the layer's own coordinates: the sentence's words in reading order, and which one is being said.
struct MarkerShape: Equatable {
    var words: [CGRect]
    var at: Int
    var exact = true        // false when the app only says where the whole paragraph is
    var window = CGRect.zero
    var paused = false
}

final class MarkerLayer: CALayer {
    private let dim = CAShapeLayer(), wide = CAShapeLayer(), word = CAShapeLayer()
    private var last: (shape: MarkerShape, style: MarkerStyle)?

    override init() {
        super.init()
        dim.fillRule = .evenOdd
        for l in [dim, wide, word] { l.opacity = 0; addSublayer(l) }
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    var outline: CGRect? { last == nil ? nil : word.path?.boundingBox }

    func clear() {
        guard last != nil else { return }
        last = nil
        for l in [dim, wide, word] { l.opacity = 0 }
    }

    /// `still` skips the gliding, for people who prefer less motion and for taking pictures.
    func show(_ s: MarkerShape, _ style: MarkerStyle, still: Bool = false) {
        guard s.words.indices.contains(s.at) else { clear(); return }
        if let last, last.shape == s, last.style == style { return }
        let now = s.words[s.at], before = last.flatMap { $0.style == style ? $0.shape.words[$0.shape.at] : nil }
        // Glide along a line, but jump to a new one: sweeping back across the text is distracting.
        let glide = !still && before.map { abs($0.midY - now.midY) < now.height * 0.4 } ?? false
        last = (s, style)

        let color = NSColor(Look.accent), strength: Float = s.paused ? 0.45 : 1
        func rounded(_ rects: [CGRect], _ radius: CGFloat) -> CGPath {
            let p = CGMutablePath()
            for r in rects where r.width > 0 && r.height > 0 { let k = min(radius, r.width / 2, r.height / 2); p.addRoundedRect(in: r, cornerWidth: k, cornerHeight: k) }
            return p
        }
        func set(_ l: CAShapeLayer, _ path: CGPath?, _ fill: NSColor, moving: Bool) {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            if let path {
                if moving, l.opacity > 0, let from = l.presentation()?.path ?? l.path {
                    let a = CABasicAnimation(keyPath: "path")
                    a.fromValue = from; a.toValue = path; a.duration = 0.13; a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    l.add(a, forKey: "path")
                } else { l.removeAnimation(forKey: "path") }
                l.path = path; l.fillColor = fill.cgColor
            }
            CATransaction.commit()
            CATransaction.begin(); CATransaction.setAnimationDuration(still ? 0 : 0.18); CATransaction.setDisableActions(still)
            l.opacity = path == nil ? 0 : strength
            CATransaction.commit()
        }

        guard s.exact else {   // only the paragraph is known, so every look becomes a frame around it
            let r = now.insetBy(dx: -8, dy: -6)
            set(dim, style == .spotlight ? hole([r], s.window) : nil, .black.withAlphaComponent(0.55), moving: false)
            set(wide, style == .spotlight ? nil : rounded([r], 10), color.withAlphaComponent(0.13), moving: false)
            set(word, nil, color, moving: false)
            return
        }
        let bar = CGRect(x: now.minX, y: now.maxY + 1, width: now.width, height: 3)   // y grows downward here
        let soft = now.insetBy(dx: -2, dy: -2)
        switch style {
        case .box:
            set(dim, nil, .black, moving: false); set(wide, nil, color, moving: false)
            set(word, rounded([soft], 5), color.withAlphaComponent(0.38), moving: glide)
        case .underline:
            set(dim, nil, .black, moving: false); set(wide, nil, color, moving: false)
            set(word, rounded([bar], 1.5), color, moving: glide)
        case .highlighter:
            set(dim, nil, .black, moving: false); set(word, nil, color, moving: false)
            set(wide, rounded(Self.lines(Array(s.words[0...s.at])).map { $0.insetBy(dx: -2, dy: -2) }, 4), color.withAlphaComponent(0.34), moving: glide)
        case .sentence:
            set(dim, nil, .black, moving: false)
            set(wide, rounded(Self.lines(s.words).map { $0.insetBy(dx: -4, dy: -3) }, 6), color.withAlphaComponent(0.14), moving: false)
            set(word, rounded([soft], 5), color.withAlphaComponent(0.36), moving: glide)
        case .spotlight:
            // Tall enough for wrapped lines to join up, narrow enough to leave the next sentence dim.
            let lit = Self.lines(s.words).map { $0.insetBy(dx: -4, dy: -$0.height * 0.3) }
            let path = hole(lit, s.window)
            if !still, dim.opacity > 0, dim.path != path { let fade = CATransition(); fade.type = .fade; fade.duration = 0.2; dim.add(fade, forKey: "fade") }
            set(dim, path, .black.withAlphaComponent(0.55), moving: false)
            set(wide, nil, color, moving: false)
            set(word, rounded([bar], 1.5), color, moving: glide)
        }
    }

    private func hole(_ rects: [CGRect], _ window: CGRect) -> CGPath {
        rects.reduce(CGPath(rect: window, transform: nil)) { p, r in
            p.subtracting(CGPath(roundedRect: r, cornerWidth: min(7, r.width / 2), cornerHeight: min(7, r.height / 2), transform: nil))
        }
    }

    /// Joins words that share a line into one strip each.
    static func lines(_ words: [CGRect]) -> [CGRect] {
        var out: [CGRect] = []
        for w in words {
            if let l = out.last, abs(l.midY - w.midY) < min(l.height, w.height) * 0.5, w.minX >= l.minX - 2 { out[out.count - 1] = l.union(w) } else { out.append(w) }
        }
        return out
    }
}
