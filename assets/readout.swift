// Draws Readout's icon: lines of text on dark glass, with the word being read lit up and a voice inside it.
import AppKit
let n = 1024.0, i = NSImage(size: NSSize(width: n, height: n)); i.lockFocus()
func grey(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
let page = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: grey(0.17, 0.21, 0.24), ending: grey(0.04, 0.05, 0.065))!.draw(in: page, angle: -90)
let ink = grey(0.03, 0.07, 0.07), glass = (top: grey(0.68, 0.97, 0.89), bottom: grey(0.38, 0.80, 0.71))
func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ c: NSColor) { c.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill() }
let text = NSColor.white
bar(236, 706, 552, 56, 28, text)
bar(236, 484, 70, 56, 28, text)
bar(718, 484, 70, 56, 28, text)
bar(236, 262, 340, 56, 28, text)
let word = NSBezierPath(roundedRect: NSRect(x: 346, y: 404, width: 332, height: 216), xRadius: 66, yRadius: 66)
NSGradient(starting: glass.top, ending: glass.bottom)!.draw(in: word, angle: -90)
for (k, h) in [60.0, 128, 92, 44].enumerated() { bar(415 + Double(k) * 55, 512 - h / 2, 30, h, 15, ink) }
// A thin edge of light, as on the player.
let edge = NSBezierPath(roundedRect: NSRect(x: 103, y: 103, width: 818, height: 818), xRadius: 182, yRadius: 182); edge.lineWidth = 6
grey(1, 1, 1, 0.14).setStroke(); edge.stroke()
i.unlockFocus()
try! NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
