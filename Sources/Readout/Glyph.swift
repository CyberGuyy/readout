// Readout's mark: lines of text with one word highlighted. assets/readout.swift draws the app icon the same way.
import AppKit
import VoiceCore
import SwiftUI

enum Glyph {
    /// Where the highlighted word can be on the middle line, in an 18 by 18 square counted from the top.
    private static let stops: [CGRect] = [CGRect(x: 1, y: 6, width: 7, height: 6), CGRect(x: 5.5, y: 6, width: 7, height: 6), CGRect(x: 10, y: 6, width: 7, height: 6)]

    /// White like the other icons at rest; in Readout's own yellow, with the word moving along, while it reads.
    static func menuBar(step: Int, lit: Bool, faint: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let color = lit ? NSColor(Look.accent).withAlphaComponent(faint ? 0.6 : 1) : .black
            color.setFill()
            func bar(_ r: CGRect, _ radius: CGFloat) { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill() }
            bar(CGRect(x: 1, y: 2, width: 16, height: 2), 1)
            bar(CGRect(x: 1, y: 14, width: 10, height: 2), 1)
            let word = stops[step % stops.count]
            bar(word, 1.8)
            if word.minX > 3 { bar(CGRect(x: 1, y: 8, width: word.minX - 2.5, height: 2), 1) }
            if word.maxX < 15 { bar(CGRect(x: word.maxX + 1.5, y: 8, width: 17 - word.maxX - 1.5, height: 2), 1) }
            return true
        }
        image.isTemplate = !lit
        image.accessibilityDescription = "Readout"
        return image
    }
}
