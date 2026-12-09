import Testing
import SwiftUI
import AppKit
@testable import DesignSystem

@MainActor
struct SnapshotTests {
    struct Device { let name: String; let size: CGSize; let layout: LayoutClass; let topInset: CGFloat }
    static let devices = [
        Device(name: "iphone", size: CGSize(width: 402, height: 874), layout: .compact, topInset: 54),
        Device(name: "ipad", size: CGSize(width: 1194, height: 834), layout: .regular, topInset: 0),
        Device(name: "mac", size: CGSize(width: 1100, height: 720), layout: .regular, topInset: 0),
    ]
    static let variants = ["preset-needle", "chromatic-strobe", "chromatic-strobe-sharp"]

    static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAPSHOTS"] == "1"))
    func renderSnapshots() throws {
        for d in Self.devices {
            let dir = Self.root.appendingPathComponent("Design/Snapshots/\(d.name)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var cells: [[CGImage]] = []
            for t in ThemeID.allCases {
                var row: [CGImage] = []
                for (vi, v) in Self.variants.enumerated() {
                    var state = TunerDisplayState.sample(theme: t, strobe: vi >= 1, layout: d.layout)
                    if vi == 2 { state.cents = 12; state.hz = 443.5; state.isInTune = false; state.strobePhase = 2.4 }
                    let view = TunerScreenLayout(state: state).padding(.top, d.topInset)
                        .frame(width: d.size.width, height: d.size.height)
                    let r = ImageRenderer(content: view); r.scale = 2
                    let img = try #require(r.cgImage)
                    let rep = NSBitmapImageRep(cgImage: img)
                    try #require(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent("\(t.rawValue)-\(v).png"))
                    row.append(img)
                }
                cells.append(row)
            }
            try contactSheet(cells, device: d).write(to: Self.root.appendingPathComponent("Design/Snapshots/contact-\(d.name).png"))
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAPSHOTS"] == "1"))
    func renderIconContactSheet() throws {
        let big: CGFloat = 300, small: CGFloat = 29, gap: CGFloat = 16
        let themes = ThemeID.allCases
        let W = Int(gap + CGFloat(themes.count) * (big + gap)), H = Int(gap * 3 + big + 70)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let g = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g
        NSColor(white: 0.5, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
        g.cgContext.interpolationQuality = .high
        for (i, t) in themes.enumerated() {
            let url = Self.root.appendingPathComponent("Design/Icon/\(t.rawValue)/icon-1024.png")
            let img = try #require(NSImage(contentsOf: url))
            let x = gap + CGFloat(i) * (big + gap)
            NSBezierPath(roundedRect: NSRect(x: x, y: CGFloat(H) - gap - big, width: big, height: big), xRadius: big * 0.2237, yRadius: big * 0.2237).addClip()
            img.draw(in: NSRect(x: x, y: CGFloat(H) - gap - big, width: big, height: big))
            g.cgContext.resetClip()
            // 29 pt (x1 and x2) renders.
            for (j, px) in [small, small * 2].enumerated() {
                let r = NSRect(x: x + CGFloat(j) * 80, y: gap, width: px, height: px)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: r, xRadius: px * 0.2237, yRadius: px * 0.2237).addClip()
                img.draw(in: r); NSGraphicsContext.restoreGraphicsState()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try #require(rep.representation(using: .png, properties: [:])).write(to: Self.root.appendingPathComponent("Design/Snapshots/contact-icons.png"))
    }

    private func contactSheet(_ cells: [[CGImage]], device d: Device) throws -> Data {
        let cw: CGFloat = d.layout == .compact ? 300 : 560
        let ch = cw * d.size.height / d.size.width
        let gap: CGFloat = 14, label: CGFloat = 22, left: CGFloat = 80
        let cols = Self.variants.count, rows = ThemeID.allCases.count
        let W = Int(left + CGFloat(cols) * (cw + gap) + gap), H = Int(label + CGFloat(rows) * (ch + gap) + gap)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let g = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g
        NSColor(white: 0.5, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
        g.cgContext.interpolationQuality = .high
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white]
        for (c, v) in Self.variants.enumerated() {
            NSAttributedString(string: v, attributes: attrs).draw(at: NSPoint(x: left + CGFloat(c) * (cw + gap) + gap, y: CGFloat(H) - 18))
        }
        for (r, t) in ThemeID.allCases.enumerated() {
            let y = CGFloat(H) - label - CGFloat(r + 1) * (ch + gap)
            NSAttributedString(string: t.title, attributes: attrs).draw(at: NSPoint(x: 10, y: y + ch / 2))
            for c in 0..<cols {
                g.cgContext.draw(cells[r][c], in: CGRect(x: left + CGFloat(c) * (cw + gap) + gap, y: y, width: cw, height: ch))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}
