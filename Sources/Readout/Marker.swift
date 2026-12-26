// The five looks for following along, drawn the same way on screen and in the Settings previews.
import AppKit
import SwiftUI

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
    private static let tint = NSColor(red: 0xB1 / 255, green: 0x9D / 255, blue: 1, alpha: 1)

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

        let color = Self.tint, strength: Float = s.paused ? 0.45 : 1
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

// MARK: - Settings preview

/// A sentence with the marker running through it.
final class PreviewText: NSView {
    static let sample = "The build is done and every check passes. Should I delete the old backups, or keep them until Friday?"
    var style: MarkerStyle { didSet { marker.clear() } }
    private let storage: NSTextStorage, layout = NSLayoutManager(), box = NSTextContainer(), marker = MarkerLayer()
    private(set) var step = 0
    private var timer: Timer?
    private let words: [(range: NSRange, sentence: Int)]

    init(_ style: MarkerStyle) {
        self.style = style
        let p = NSMutableParagraphStyle(); p.lineSpacing = 6
        storage = NSTextStorage(string: Self.sample, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 1, alpha: 0.9), .paragraphStyle: p])
        var n = 0
        words = Match.words(Self.sample).map { w in defer { if ".?!".contains(w.text.last!) { n += 1 } }; return (NSRange(w.range, in: Self.sample), n) }
        super.init(frame: .zero)
        box.lineFragmentPadding = 0
        layout.addTextContainer(box); storage.addLayoutManager(layout)
        wantsLayer = true
        layer?.addSublayer(marker)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        timer?.invalidate(); timer = nil
        guard window != nil else { return }
        let t = Timer(timeInterval: 0.27, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.advance() } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func advance(still: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        step = (step + 1) % words.count
        mark(still: still)
    }
    func mark(still: Bool) {
        box.size = NSSize(width: max(50, bounds.width - 8), height: 500)
        func rect(_ r: NSRange) -> CGRect { layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: box).offsetBy(dx: 4, dy: 6) }
        let mine = words.indices.filter { words[$0].sentence == words[step].sentence }
        // Line spacing is part of the measured height; the marker wants just the letters.
        let rects = mine.map { i -> CGRect in var r = rect(words[i].range); r.size.height = 16; return r }
        marker.show(MarkerShape(words: rects, at: step - mine[0], window: bounds), style, still: still)
    }
    override func draw(_ dirty: NSRect) {
        box.size = NSSize(width: max(50, bounds.width - 8), height: 500)
        layout.drawGlyphs(forGlyphRange: layout.glyphRange(for: box), at: NSPoint(x: 4, y: 6))
    }
}

struct MarkerPreview: NSViewRepresentable {
    let style: MarkerStyle
    func makeNSView(context: Context) -> PreviewText { PreviewText(style) }
    func updateNSView(_ v: PreviewText, context: Context) { if v.style != style { v.style = style } }
}

struct StyleRow: View {
    let style: MarkerStyle, chosen: Bool
    let choose: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(style.name).fontWeight(.semibold)
                    Text(style.note).foregroundStyle(.secondary)
                    Spacer()
                    if chosen { Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(lavender) }
                }.padding(.horizontal, 4)
                MarkerPreview(style: style).frame(height: 52).allowsHitTesting(false).accessibilityHidden(true)
            }
            .padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 10).fill(chosen ? lavender.opacity(0.1) : .white.opacity(over ? 0.05 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? lavender.opacity(0.6) : .white.opacity(0.08)))
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .accessibilityLabel("\(style.name). \(style.note)").accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
