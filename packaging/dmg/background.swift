// Draws the DMG window background (640×400 pt) as background.png and background@2x.png next to this file.
// Run: swift packaging/dmg/background.swift. Icon centres must match settings.py: app (160, 170), Applications (480, 170).
// Light on purpose: Finder draws icon labels black, even in dark mode. The hint stays above y 330, where Finder's
// path and status bars would cover it for people who turned them on.
import AppKit

let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let (W, H): (CGFloat, CGFloat) = (640, 400)

for scale in [1, 2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W) * scale, pixelsHigh: Int(H) * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let top = { (y: CGFloat) in H - y }   // layout below is in Finder's top-left coordinates

    // Near-white with soft colour washes, like the reader's glass
    NSColor(red: 0.975, green: 0.975, blue: 0.99, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
    for (x, y, r, c) in [(40.0, 20.0, 320.0, NSColor(red: 0.80, green: 0.93, blue: 0.70, alpha: 0.55)),
                         (620.0, 60.0, 330.0, NSColor(red: 0.98, green: 0.78, blue: 0.85, alpha: 0.55)),
                         (480.0, 420.0, 360.0, NSColor(red: 0.76, green: 0.84, blue: 1.00, alpha: 0.60)),
                         (120.0, 410.0, 300.0, NSColor(red: 0.88, green: 0.80, blue: 1.00, alpha: 0.50))] {
        NSGradient(colors: [c, c.withAlphaComponent(0)])!
            .draw(fromCenter: NSPoint(x: x, y: top(y)), radius: 0, toCenter: NSPoint(x: x, y: top(y)), radius: r, options: [])
    }

    func text(_ s: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, y: CGFloat) {
        let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                           .foregroundColor: NSColor(white: 0.11, alpha: alpha)])
        a.draw(at: NSPoint(x: (W - a.size().width) / 2, y: top(y) - a.size().height / 2))
    }
    text("Drag Mboxer to Applications", size: 20, weight: .semibold, alpha: 1, y: 44)
    text("First launch: right-click Mboxer in Applications and choose Open.", size: 12, weight: .regular, alpha: 0.6, y: 300)

    // Arrow from the app to Applications, in the icon's indigo
    let y = top(170)
    NSColor(red: 0.36, green: 0.36, blue: 0.84, alpha: 1).set()
    let shaft = NSBezierPath(); shaft.move(to: NSPoint(x: 262, y: y)); shaft.line(to: NSPoint(x: 370, y: y))
    shaft.lineWidth = 6; shaft.lineCapStyle = .round; shaft.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 356, y: y + 16)); head.line(to: NSPoint(x: 376, y: y)); head.line(to: NSPoint(x: 356, y: y - 16))
    head.lineWidth = 6; head.lineCapStyle = .round; head.lineJoinStyle = .round; head.stroke()

    NSGraphicsContext.current = nil
    let name = scale == 1 ? "background.png" : "background@2x.png"
    try! rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name))
}
