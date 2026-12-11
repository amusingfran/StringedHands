// Renders Stringed Hands's app icon (1024 px master) and every size macOS needs, then packs them
// into app/Resources/AppIcon.icns with iconutil. Run: swift scripts/make-icon.swift
// The mark: six strings converging on one amber point (the hub), which rings outward.
import AppKit
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
let out = root.appendingPathComponent("app/Resources/AppIcon.icns")

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

/// The icon at `px` pixels square, on the macOS icon grid (824 px body inside 1024).
func render(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)
    let amber = rgb(0xFFB547)

    // Soft drop shadow under the body.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.set()
    rgb(0x232A52).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    // Deep navy, lighter at the top.
    NSGradient(colors: [rgb(0x232A52), rgb(0x0D1024)])!.draw(in: body, angle: -90)
    let hub = NSPoint(x: body.midX, y: body.minY + 330 * s)
    NSGradient(colors: [amber.withAlphaComponent(0.42), amber.withAlphaComponent(0)])!
        .draw(fromCenter: hub, radius: 0, toCenter: hub, radius: 300 * s, options: [])
    // Six strings, heavy to light like a guitar's, running off the top edge into the hub.
    for i in 0..<6 {
        let x = body.midX + (CGFloat(i) / 5 - 0.5) * 560 * s
        let p = NSBezierPath()
        p.move(to: NSPoint(x: x, y: body.maxY + 20 * s))
        p.line(to: hub)
        p.lineWidth = (17 - 1.4 * CGFloat(i)) * s
        p.lineCapStyle = .round
        rgb(0xF4F1EA, 0.95).setStroke()
        p.stroke()
    }
    // The sound ringing out of the hub.
    for (r, a) in [(112.0, 0.55), (170.0, 0.25)] {
        let o = NSBezierPath(ovalIn: NSRect(x: hub.x - r * s, y: hub.y - r * s, width: 2 * r * s, height: 2 * r * s))
        o.lineWidth = 8 * s
        amber.withAlphaComponent(a).setStroke()
        o.stroke()
    }
    amber.setFill()
    NSBezierPath(ovalIn: NSRect(x: hub.x - 58 * s, y: hub.y - 58 * s, width: 116 * s, height: 116 * s)).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Thin inner rim.
    NSColor.white.withAlphaComponent(0.10).setStroke()
    let rim = NSBezierPath(roundedRect: body.insetBy(dx: 2 * s, dy: 2 * s), xRadius: 183 * s, yRadius: 183 * s)
    rim.lineWidth = 3 * s
    rim.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try render(base * scale).representation(using: .png, properties: [:])!
            .write(to: iconset.appendingPathComponent(name))
    }
}
try render(1024).representation(using: .png, properties: [:])!
    .write(to: root.appendingPathComponent("docs/screenshots/app-icon.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote \(out.path)" : "iconutil failed")
