import AppKit
let n = 1024.0, i = NSImage(size: NSSize(width: n, height: n)); i.lockFocus()
NSColor(red: 0.075, green: 0.075, blue: 0.09, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
// A canopy made of radio waves, with a dot hanging under it.
let lav = NSColor(red: 0xB1 / 255, green: 0x9D / 255, blue: 1, alpha: 1), c = NSPoint(x: 512, y: 400)
for (r, a) in [(130.0, 1.0), (230, 0.75), (330, 0.5)] {
    let p = NSBezierPath(); p.appendArc(withCenter: c, radius: r, startAngle: 35, endAngle: 145)
    p.lineWidth = 48; p.lineCapStyle = .round; lav.withAlphaComponent(a).setStroke(); p.stroke()
}
NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: c.x - 52, y: c.y - 82, width: 104, height: 104)).fill()
i.unlockFocus()
try! NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
