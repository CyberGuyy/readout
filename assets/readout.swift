// Draws Readout's icon: lines of text on a dark page, with the word being read standing out and a voice inside it.
import AppKit
let n = 1024.0, i = NSImage(size: NSSize(width: n, height: n)); i.lockFocus()
func grey(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
let page = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: grey(0.2, 0.2, 0.22), ending: grey(0.07, 0.07, 0.08))!.draw(in: page, angle: -90)
let ink = grey(0.08, 0.08, 0.09), lit = (top: grey(1, 1, 1), bottom: grey(0.86, 0.86, 0.89))
func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ c: NSColor) { c.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill() }
let text = grey(0.52, 0.53, 0.57)
bar(236, 706, 552, 56, 28, text)
bar(236, 484, 70, 56, 28, text)
bar(718, 484, 70, 56, 28, text)
bar(236, 262, 340, 56, 28, text)
let word = NSBezierPath(roundedRect: NSRect(x: 346, y: 404, width: 332, height: 216), xRadius: 66, yRadius: 66)
NSGradient(starting: lit.top, ending: lit.bottom)!.draw(in: word, angle: -90)
for (k, h) in [60.0, 128, 92, 44].enumerated() { bar(415 + Double(k) * 55, 512 - h / 2, 30, h, 15, ink) }
// A thin edge of light, as on the dot.
let edge = NSBezierPath(roundedRect: NSRect(x: 103, y: 103, width: 818, height: 818), xRadius: 182, yRadius: 182); edge.lineWidth = 6
grey(1, 1, 1, 0.14).setStroke(); edge.stroke()
i.unlockFocus()
try! NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
