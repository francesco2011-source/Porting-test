// Draws the app icon (1024×1024 PNG): a chip on a dark gradient squircle. usage: swift make_icon.swift out.png
import AppKit

let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let squircle = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.22, alpha: 1),
                    NSColor(calibratedRed: 0.28, green: 0.16, blue: 0.48, alpha: 1)])!.draw(in: squircle, angle: -60)
// chip
let chip = NSRect(x: 322, y: 322, width: 380, height: 380)
NSColor(calibratedRed: 0.45, green: 0.85, blue: 1.0, alpha: 1).setStroke()
NSColor(calibratedWhite: 1, alpha: 0.08).setFill()
let chipPath = NSBezierPath(roundedRect: chip, xRadius: 48, yRadius: 48)
chipPath.lineWidth = 26
chipPath.fill(); chipPath.stroke()
for i in 0..<4 {
    let o = CGFloat(i) * 86 + 383
    for (a, b) in [(NSPoint(x: o, y: 322), NSPoint(x: o, y: 250)), (NSPoint(x: o, y: 702), NSPoint(x: o, y: 774)),
                   (NSPoint(x: 322, y: o), NSPoint(x: 250, y: o)), (NSPoint(x: 702, y: o), NSPoint(x: 774, y: o))] {
        let p = NSBezierPath(); p.move(to: a); p.line(to: b); p.lineWidth = 22; p.lineCapStyle = .round; p.stroke()
    }
}
// arrows: x86 → arm
let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 150, weight: .heavy), .foregroundColor: NSColor.white]
let s = NSAttributedString(string: "⟳", attributes: attrs)
let sz = s.size()
s.draw(at: NSPoint(x: (size - sz.width) / 2, y: (size - sz.height) / 2))
img.unlockFocus()

let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
