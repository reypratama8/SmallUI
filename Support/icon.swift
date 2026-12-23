import AppKit
// Draws the app icon: a monitor holding a full-size window and a smaller copy of it.
let out = CommandLine.arguments[1]
for (pt, scale) in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)] {
    let px = pt * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ c: NSColor) {
        c.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
    }
    box(100, 100, 824, 824, 185, NSColor(srgbRed: 0.09, green: 0.29, blue: 0.27, alpha: 1))
    box(462, 230, 100, 110, 0, .white)
    box(362, 210, 300, 44, 22, .white)
    box(212, 320, 600, 420, 44, .white)
    box(250, 358, 524, 344, 18, NSColor(srgbRed: 0.09, green: 0.29, blue: 0.27, alpha: 1))
    box(284, 392, 270, 276, 22, NSColor(srgbRed: 0.55, green: 0.80, blue: 0.74, alpha: 1))
    box(586, 538, 154, 130, 22, NSColor(srgbRed: 1.0, green: 0.76, blue: 0.36, alpha: 1))
    let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + name))
}
