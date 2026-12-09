// Renders String Hub's app icon (1024 px master) and every size macOS needs, then packs them
// into app/Resources/AppIcon.icns with iconutil. Run: swift scripts/make-icon.swift
// The glyph is Phosphor's guitar (MIT, assets/icons/Phosphor-LICENSE.txt).
import AppKit
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let svg = root.appendingPathComponent("assets/icons/guitar-fill.svg")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
let out = root.appendingPathComponent("app/Resources/AppIcon.icns")

func rgb(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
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

    // Soft drop shadow under the body.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.set()
    rgb(0x2B3FD6).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Cobalt to violet body, warm amber glow at the bottom (the Tabs hue).
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [rgb(0x3A57F0), rgb(0x2B3FD6), rgb(0x5B2FC9)], atLocations: [0, 0.5, 1],
               colorSpace: .sRGB)!.draw(in: body, angle: -60)
    NSGradient(colors: [rgb(0xF6A73A).withAlphaComponent(0.55), rgb(0xF6A73A).withAlphaComponent(0)])!
        .draw(fromCenter: NSPoint(x: body.midX, y: body.minY), radius: 0,
              toCenter: NSPoint(x: body.midX, y: body.minY), radius: 620 * s, options: [])
    // Top sheen.
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Thin inner rim.
    rgb(0xFFFFFF).withAlphaComponent(0.16).setStroke()
    let rim = NSBezierPath(roundedRect: body.insetBy(dx: 2 * s, dy: 2 * s), xRadius: 183 * s, yRadius: 183 * s)
    rim.lineWidth = 3 * s
    rim.stroke()

    // The guitar, white, centred.
    if let glyph = NSImage(contentsOf: svg) {
        let g = 560 * s
        let r = NSRect(x: body.midX - g / 2, y: body.midY - g / 2, width: g, height: g)
        let tinted = NSImage(size: r.size, flipped: false) { rect in
            glyph.draw(in: rect)
            NSColor.white.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        NSGraphicsContext.saveGraphicsState()
        let gs = NSShadow()
        gs.shadowColor = NSColor.black.withAlphaComponent(0.25)
        gs.shadowBlurRadius = 18 * s
        gs.shadowOffset = NSSize(width: 0, height: -8 * s)
        gs.set()
        tinted.draw(in: r)
        NSGraphicsContext.restoreGraphicsState()
    }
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
