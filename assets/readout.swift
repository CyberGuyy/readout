// Draws Readout's icon: a highlighter-yellow page, with the word being read picked out in ink.
import AppKit
let n = 1024.0, i = NSImage(size: NSSize(width: n, height: n)); i.lockFocus()
let yellow = NSColor(srgbRed: 1, green: 0.82, blue: 0.24, alpha: 1), ink = NSColor(red: 0.098, green: 0.086, blue: 0.062, alpha: 1)
let page = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(srgbRed: 1, green: 0.86, blue: 0.27, alpha: 1), ending: NSColor(srgbRed: 1, green: 0.74, blue: 0.05, alpha: 1))!.draw(in: page, angle: -90)
func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ c: NSColor) { c.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill() }
bar(232, 690, 560, 60, 30, ink)
bar(232, 482, 96, 60, 30, ink)
bar(364, 410, 300, 204, 50, ink)
bar(700, 482, 92, 60, 30, ink)
bar(232, 274, 350, 60, 30, ink)
// The word is being said, so there's a voice inside it.
for (k, h) in [64.0, 124, 84].enumerated() { bar(434 + Double(k) * 62, 512 - h / 2, 32, h, 16, yellow) }
i.unlockFocus()
try! NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
