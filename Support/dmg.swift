import AppKit
// Draws the background of the install window. The top stays empty, because Finder's tab bar covers it on some Macs. Icon positions must match layout() in build.sh.
let size = NSSize(width: 640, height: 600)
let teal = NSColor(srgbRed: 0.09, green: 0.29, blue: 0.27, alpha: 1)
for scale in [1, 2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(starting: NSColor(srgbRed: 0.80, green: 0.91, blue: 0.88, alpha: 1),
               ending: NSColor(srgbRed: 0.95, green: 0.98, blue: 0.97, alpha: 1))!.draw(in: NSRect(origin: .zero, size: size), angle: 90)
    func text(_ s: String, _ top: Double, _ font: NSFont, _ alpha: Double) {
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: teal.withAlphaComponent(alpha)])
        a.draw(at: NSPoint(x: (size.width - a.size().width) / 2, y: size.height - top - a.size().height))
    }
    text("Drag Small UI to Applications", 56, .systemFont(ofSize: 24, weight: .bold), 1)
    text("Then open it from your Applications folder", 90, .systemFont(ofSize: 13), 0.8)
    // The arrow between the two icons, whose centers are 205 pt from the top.
    let y = size.height - 205, arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 278, y: y)); arrow.line(to: NSPoint(x: 360, y: y))
    arrow.move(to: NSPoint(x: 340, y: y + 20)); arrow.line(to: NSPoint(x: 360, y: y)); arrow.line(to: NSPoint(x: 340, y: y - 20))
    arrow.lineWidth = 7; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
    NSColor(srgbRed: 0.93, green: 0.62, blue: 0.16, alpha: 1).setStroke(); arrow.stroke()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(CommandLine.arguments[1])/bg\(scale).png"))
}
