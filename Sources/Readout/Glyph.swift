// Readout's mark: lines of text with one word highlighted. assets/readout.swift draws the app icon the same way.
import AppKit
import VoiceCore
import SwiftUI

enum Glyph {
    /// Lines at rest, and a solid tile with the lines cut out of it while it reads. It never moves.
    static func menuBar(lit: Bool, faint: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ radius: Double) { NSBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius).fill() }
            NSColor.black.withAlphaComponent(faint ? 0.6 : 1).setFill()
            if lit {
                bar(0, 0, 18, 18, 4.5)
                let c = NSGraphicsContext.current!.cgContext
                c.setBlendMode(.clear); c.translateBy(x: 9, y: 9); c.scaleBy(x: 0.72, y: 0.72); c.translateBy(x: -9, y: -9)
            }
            bar(1, 2, 16, 2, 1)
            bar(1, 8, 3, 2, 1); bar(5.5, 6, 7, 6, 1.8); bar(14, 8, 3, 2, 1)
            bar(1, 14, 10, 2, 1)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = lit ? "Readout, reading" : "Readout"
        return image
    }
}
