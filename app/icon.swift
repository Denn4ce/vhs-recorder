// Draws the app icon: a videocassette with a recording light and a camcorder date stamp.
// Usage: swift icon.swift OUTPUT.png
import AppKit

let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

func rgb(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}
func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ colour: NSColor) {
    colour.setFill()
    NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
}

// Background tile on Apple's icon grid: 824 px square with a soft shadow.
let tile = box(100, 100, 824, 824, 186)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowBlurRadius = 28
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.set()
rgb(0x1c2150).setFill()
tile.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(colors: [rgb(0x14163a), rgb(0x34307a)])!.draw(in: tile, angle: 90)

// Cassette body.
let body = box(176, 270, 672, 440, 44)
NSGradient(colors: [rgb(0x0e0e12), rgb(0x2b2b33)])!.draw(in: body, angle: 90)
rgb(0x4a4a56).setStroke()
body.lineWidth = 4
body.stroke()

// Label with retro stripes.
rgb(0xf3ead7).setFill()
box(216, 364, 592, 306, 22).fill()
for (i, colour) in [0xe5484d, 0xf2862e, 0xf6c445, 0x2aa7a0].enumerated() {
    rgb(colour).setFill()
    NSRect(x: 216, y: 612 - CGFloat(i) * 30, width: 592, height: 30).fill()
}

// Window with two reels.
rgb(0x17171c).setFill()
box(276, 396, 472, 126, 63).fill()
for x in [CGFloat(346), 678] {
    circle(x, 459, 50, rgb(0xf3ead7))
    circle(x, 459, 22, rgb(0x17171c))
    for k in 0..<6 {
        let a = CGFloat(k) * .pi / 3
        circle(x + cos(a) * 34, 459 + sin(a) * 34, 7, rgb(0x17171c))
    }
}

// Camcorder stamp between the reels.
let stamp = NSAttributedString(string: "01  1\n12:00", attributes: [
    .font: NSFont.monospacedSystemFont(ofSize: 36, weight: .bold), .foregroundColor: rgb(0xffffff),
    .paragraphStyle: { let p = NSMutableParagraphStyle(); p.alignment = .center; return p }()])
stamp.draw(in: NSRect(x: 412, y: 414, width: 200, height: 92))

// Lower grip and recording light.
rgb(0x3a3a45).setFill()
box(340, 292, 344, 42, 12).fill()
circle(804, 744, 62, rgb(0xffffff))
circle(804, 744, 46, rgb(0xe5484d))

try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
