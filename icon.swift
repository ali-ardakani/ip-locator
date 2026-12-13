// Draws the IP Guard app icon to a 1024x1024 PNG: swift icon.swift out.png
import Cocoa

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

// macOS icon grid: 824pt tile centred in 1024, with a drop shadow.
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
rgb(0x111827).setFill()
tilePath.fill()
ctx.restoreGState()

// Background gradient: deep indigo to teal.
ctx.saveGState()
tilePath.addClip()
NSGradient(colors: [rgb(0x1E1B4B), rgb(0x3730A3), rgb(0x0E7490)],
           atLocations: [0, 0.5, 1], colorSpace: .sRGB)!.draw(in: tile, angle: -60)

// Faint globe behind the letters.
let center = NSPoint(x: 512, y: 470)
let r: CGFloat = 330
rgb(0xFFFFFF, 0.10).setStroke()
let globe = NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
globe.lineWidth = 10
globe.stroke()
for f: CGFloat in [0.38, 0.75] {
    let m = NSBezierPath(ovalIn: NSRect(x: center.x - r * f, y: center.y - r, width: 2 * r * f, height: 2 * r))
    m.lineWidth = 8; m.stroke()
}
for dy: CGFloat in [-0.5, 0, 0.5] {
    let y = center.y + r * dy
    let half = sqrt(r * r - (r * dy) * (r * dy))
    let l = NSBezierPath()
    l.move(to: NSPoint(x: center.x - half, y: y)); l.line(to: NSPoint(x: center.x + half, y: y))
    l.lineWidth = 8; l.stroke()
}

// Soft glow at the top.
NSGradient(colors: [rgb(0xFFFFFF, 0.18), rgb(0xFFFFFF, 0)])!
    .draw(in: NSRect(x: 100, y: 620, width: 824, height: 304), angle: -90)
ctx.restoreGState()

// "IP" in heavy rounded type.
var font = NSFont.systemFont(ofSize: 430, weight: .heavy)
if let d = font.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: 430) { font = f }
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.shadowBlurRadius = 24
let text = NSAttributedString(string: "IP", attributes: [
    .font: font, .foregroundColor: NSColor.white, .shadow: shadow, .kern: -8,
])
let ts = text.size()
let textOrigin = NSPoint(x: 512 - ts.width / 2 - 30, y: 400 - ts.height / 2)
text.draw(at: textOrigin)

// A shield with a check mark, off the top-right of the "P".
let sw: CGFloat = 250, sh: CGFloat = 290
let sx = textOrigin.x + ts.width + 35 - sw / 2, sy: CGFloat = 470
let shield = NSBezierPath()
shield.move(to: NSPoint(x: sx + sw / 2, y: sy))                                       // bottom point
shield.curve(to: NSPoint(x: sx, y: sy + sh * 0.72),
             controlPoint1: NSPoint(x: sx + sw * 0.18, y: sy + sh * 0.12), controlPoint2: NSPoint(x: sx, y: sy + sh * 0.40))
shield.line(to: NSPoint(x: sx, y: sy + sh * 0.86))
shield.curve(to: NSPoint(x: sx + sw / 2, y: sy + sh),
             controlPoint1: NSPoint(x: sx + sw * 0.20, y: sy + sh * 0.88), controlPoint2: NSPoint(x: sx + sw * 0.38, y: sy + sh * 0.94))
shield.curve(to: NSPoint(x: sx + sw, y: sy + sh * 0.86),
             controlPoint1: NSPoint(x: sx + sw * 0.62, y: sy + sh * 0.94), controlPoint2: NSPoint(x: sx + sw * 0.80, y: sy + sh * 0.88))
shield.line(to: NSPoint(x: sx + sw, y: sy + sh * 0.72))
shield.curve(to: NSPoint(x: sx + sw / 2, y: sy),
             controlPoint1: NSPoint(x: sx + sw, y: sy + sh * 0.40), controlPoint2: NSPoint(x: sx + sw * 0.82, y: sy + sh * 0.12))
shield.close()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: NSColor.black.withAlphaComponent(0.4).cgColor)
rgb(0x059669).setFill()
shield.fill()
ctx.restoreGState()
ctx.saveGState()
shield.addClip()
NSGradient(colors: [rgb(0x34D399), rgb(0x047857)])!.draw(in: shield.bounds, angle: -90)
ctx.restoreGState()
rgb(0xFFFFFF, 0.9).setStroke()
shield.lineWidth = 10
shield.stroke()
let check = NSBezierPath()
check.move(to: NSPoint(x: sx + sw * 0.28, y: sy + sh * 0.52))
check.line(to: NSPoint(x: sx + sw * 0.45, y: sy + sh * 0.36))
check.line(to: NSPoint(x: sx + sw * 0.74, y: sy + sh * 0.68))
check.lineWidth = 30
check.lineCapStyle = .round
check.lineJoinStyle = .round
NSColor.white.setStroke()
check.stroke()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
