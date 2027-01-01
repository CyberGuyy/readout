// Readout's mark: lines of text with one word highlighted. assets/readout.swift draws the app icon the same way.
import AppKit
import VoiceCore
import SwiftUI

enum Glyph {
    /// White like the other icons at rest, and in Readout's own colour while it reads. It never moves.
    static func menuBar(lit: Bool, faint: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let color = lit ? NSColor(Look.accent).withAlphaComponent(faint ? 0.6 : 1) : .black
            color.setFill()
            func bar(_ r: CGRect, _ radius: CGFloat) { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill() }
            bar(CGRect(x: 1, y: 2, width: 16, height: 2), 1)
            bar(CGRect(x: 1, y: 14, width: 10, height: 2), 1)
            bar(CGRect(x: 5.5, y: 6, width: 7, height: 6), 1.8)
            bar(CGRect(x: 1, y: 8, width: 3, height: 2), 1)
            bar(CGRect(x: 14, y: 8, width: 3, height: 2), 1)
            return true
        }
        image.isTemplate = !lit
        image.accessibilityDescription = "Readout"
        return image
    }
}
