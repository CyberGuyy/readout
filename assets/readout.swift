import AppKit
let n = 1024.0, i = NSImage(size: NSSize(width: n, height: n)); i.lockFocus()
NSColor(red: 0.075, green: 0.075, blue: 0.09, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: NSColor) {
    c.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: min(w, h) / 2, yRadius: min(w, h) / 2).fill()
}
// Lines of text on the left turning into a sound wave on the right.
let white = NSColor(white: 1, alpha: 0.85), lav = NSColor(red: 0xB1 / 255, green: 0x9D / 255, blue: 1, alpha: 1)
for (k, w) in [230.0, 170, 230, 120].enumerated() { bar(230, 640 - Double(k) * 100, w, 44, white) }
for (k, h) in [180.0, 400, 280, 130].enumerated() { bar(530 + Double(k) * 76, 512 - h / 2, 44, h, lav) }
i.unlockFocus()
try! NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
