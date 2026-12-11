import AppKit
import CoreText
import QuartzCore
import StringHubDesign
import StringHubKit
import SwiftUI

/// Bravura (SMuFL) if it is bundled or in the repo's assets; otherwise glyphs fall back to Unicode
/// Musical Symbols through the system font cascade.
@MainActor
enum MusicFont {
    static let bravuraAvailable: Bool = {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("Fonts/Bravura.otf"),
            URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../assets/fonts/Bravura.otf").standardized,
        ].compactMap { $0 }
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            return true
        }
        return false
    }()
}

/// The document: every system of the current layout, drawn from Rust's primitives.
final class TabDocumentView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    var store: HubStore?
    var layout: LayoutInfo?
    private var prims: [Int: [Prim]] = [:]
    private var lines: [String: CTLine] = [:]
    /// Settings › Display › Line opacity: multiplies the `notation-line` token (strings, bar lines).
    var lineOpacity: CGFloat = 0.5 {
        didSet {
            guard lineOpacity != oldValue else { return }
            lines.removeAll()
            needsDisplay = true
        }
    }
    let band = CALayer()
    let bandTab = CALayer()
    let line = CALayer()
    private var loopLayers: [CALayer] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        for l in [band, bandTab, line] {
            l.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "hidden": NSNull()]
            l.isHidden = true
            layer?.addSublayer(l)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged), name: .studioThemeChanged, object: nil)
        applyColors()
        setAccessibilityRole(.group)
        setAccessibilityLabel("Tab")
    }

    required init?(coder: NSCoder) { fatalError() }


    func setLayout(_ l: LayoutInfo) {
        layout = l
        prims.removeAll()
        lines.removeAll(keepingCapacity: true)
        setFrameSize(NSSize(width: CGFloat(l.width), height: CGFloat(l.height)))
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        themeChanged()
    }

    @objc private func themeChanged() {
        lines.removeAll()
        applyColors()
        needsDisplay = true
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            band.backgroundColor = Tokens.cursorBand.nsColor.cgColor
            bandTab.backgroundColor = Tokens.accentPrimary.nsColor.cgColor
            line.backgroundColor = Tokens.cursorLine.nsColor.cgColor
            for l in loopLayers { l.backgroundColor = Tokens.loopRegion.nsColor.cgColor }
        }
    }

    private func color(_ r: Role) -> NSColor {
        switch r {
        case .ink: Tokens.inkPrimary.nsColor
        case .muted: Tokens.inkMuted.nsColor
        case .staff: Tokens.notationLine.nsColor.withAlphaComponent(lineOpacity)
        // A track's colour in a multitrack score: the theme's section hues, all AA on the canvas.
        case .accent(let i): Self.trackHues[Int(i) % Self.trackHues.count].nsColor
        }
    }

    static let trackHues: [Token] = [Tokens.hueToday, Tokens.hueRoutines, Tokens.hueTabs, Tokens.hueMethods,
                                     Tokens.hueVideos, Tokens.hueStats, Tokens.accentSignal, Tokens.statusWarn]

    private func ctLine(_ text: String, size: CGFloat, bold: Bool, role: Role, glyph: Bool = false) -> CTLine {
        let key = "\(glyph)|\(bold)|\(size)|\(role)|\(text)"
        if let l = lines[key] { return l }
        let font: NSFont = glyph && MusicFont.bravuraAvailable
            ? (NSFont(name: "Bravura", size: size) ?? .systemFont(ofSize: size))
            : NSFont.monospacedDigitSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
        let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color(role)])
        let l = CTLineCreateWithAttributedString(s)
        lines[key] = l
        return l
    }

    private func prims(for i: Int) -> [Prim] {
        if let p = prims[i] { return p }
        let p = store?.document?.prims(system: UInt32(i)) ?? []
        prims[i] = p
        return p
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(Tokens.surfaceCanvas.nsColor.cgColor)
        ctx.fill(dirtyRect)
        guard let layout else { return }
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (i, s) in layout.systems.enumerated() {
            let r = CGRect(x: 0, y: CGFloat(s.top) - 30, width: bounds.width, height: CGFloat(s.bottom - s.top) + 60)
            guard r.intersects(dirtyRect) else { continue }
            for p in prims(for: i) { draw(p, in: ctx) }
        }
    }

    private func draw(_ p: Prim, in ctx: CGContext) {
        switch p {
        case let .line(x1, y1, x2, y2, width, role, dashed):
            ctx.setStrokeColor(color(role).cgColor)
            ctx.setLineWidth(CGFloat(width))
            ctx.setLineDash(phase: 0, lengths: dashed ? [3, 3] : [])
            ctx.strokeLineSegments(between: [CGPoint(x: CGFloat(x1), y: CGFloat(y1)), CGPoint(x: CGFloat(x2), y: CGFloat(y2))])
            ctx.setLineDash(phase: 0, lengths: [])
        case let .rect(x, y, w, h, role):
            ctx.setFillColor(color(role).cgColor)
            ctx.fill(CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w), height: CGFloat(h)))
        case let .notehead(x, y, w, cross, open, role):
            let c = CGPoint(x: CGFloat(x), y: CGFloat(y)), w = CGFloat(w)
            ctx.saveGState()
            if cross {
                let r = w * 0.4, v = r * 0.85
                ctx.setStrokeColor(color(role).cgColor)
                ctx.setLineWidth(w * 0.13)
                ctx.setLineCap(.round)
                ctx.strokeLineSegments(between: [CGPoint(x: c.x - r, y: c.y - v), CGPoint(x: c.x + r, y: c.y + v),
                                                 CGPoint(x: c.x - r, y: c.y + v), CGPoint(x: c.x + r, y: c.y - v)])
            } else {
                // Tilted up to the right (y grows downward here).
                ctx.translateBy(x: c.x, y: c.y)
                ctx.rotate(by: -20 * .pi / 180)
                if open {
                    // Hollow head (half and whole notes): a ring, thicker at the sides.
                    ctx.setStrokeColor(color(role).cgColor)
                    ctx.setLineWidth(w * 0.12)
                    ctx.strokeEllipse(in: CGRect(x: -w * 0.44, y: -w * 0.28, width: w * 0.88, height: w * 0.56))
                } else {
                    ctx.setFillColor(color(role).cgColor)
                    ctx.fillEllipse(in: CGRect(x: -w / 2, y: -w * 0.34, width: w, height: w * 0.68))
                }
            }
            ctx.restoreGState()
        case let .circle(x, y, r, role):
            ctx.setFillColor(color(role).cgColor)
            ctx.fillEllipse(in: CGRect(x: CGFloat(x - r), y: CGFloat(y - r), width: CGFloat(2 * r), height: CGFloat(2 * r)))
        case let .curve(x1, y1, cx1, cy1, cx2, cy2, x2, y2, width, role):
            ctx.setStrokeColor(color(role).cgColor)
            ctx.setLineWidth(CGFloat(width))
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: CGFloat(x1), y: CGFloat(y1)))
            ctx.addCurve(to: CGPoint(x: CGFloat(x2), y: CGFloat(y2)), control1: CGPoint(x: CGFloat(cx1), y: CGFloat(cy1)), control2: CGPoint(x: CGFloat(cx2), y: CGFloat(cy2)))
            ctx.strokePath()
            ctx.setLineCap(.butt)
        case let .text(x, y, text, size, bold, anchor, role, knockout):
            let l = ctLine(text, size: CGFloat(size), bold: bold, role: role)
            place(l, x: CGFloat(x), y: CGFloat(y), anchor: anchor, knockout: knockout, size: CGFloat(size), in: ctx)
        case let .glyph(x, y, smufl, fallback, size, role):
            if !MusicFont.bravuraAvailable {
                drawFallbackGlyph(fallback, x: CGFloat(x), y: CGFloat(y), size: CGFloat(size), color: color(role), in: ctx)
                return
            }
            let code = smufl
            guard let scalar = Unicode.Scalar(code) else { return }
            let s = CGFloat(size) * (MusicFont.bravuraAvailable ? 1 : 0.8)
            let l = ctLine(String(Character(scalar)), size: s, bold: false, role: role, glyph: true)
            place(l, x: CGFloat(x), y: CGFloat(y), anchor: .center, knockout: false, size: s, in: ctx)
        }
    }

    /// Without Bravura no system font has the Unicode music block, so draw rests, segno and coda as simple shapes.
    private func drawFallbackGlyph(_ code: UInt32, x: CGFloat, y: CGFloat, size: CGFloat, color: NSColor, in ctx: CGContext) {
        let u = size / 18
        ctx.setFillColor(color.cgColor)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(1.4 * u)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch code {
        case 0x1D13B: // whole: block hanging below a line
            ctx.fill(CGRect(x: x - 4 * u, y: y - 3 * u, width: 8 * u, height: 3 * u))
        case 0x1D13C: // half: block sitting on a line
            ctx.fill(CGRect(x: x - 4 * u, y: y, width: 8 * u, height: 3 * u))
        case 0x1D13D: // quarter: zigzag
            ctx.beginPath()
            ctx.move(to: CGPoint(x: x - 1.5 * u, y: y - 7 * u))
            ctx.addLine(to: CGPoint(x: x + 2 * u, y: y - 3 * u))
            ctx.addLine(to: CGPoint(x: x - 2 * u, y: y + 1 * u))
            ctx.addLine(to: CGPoint(x: x + 2 * u, y: y + 4 * u))
            ctx.addQuadCurve(to: CGPoint(x: x, y: y + 8 * u), control: CGPoint(x: x - 4 * u, y: y + 4 * u))
            ctx.strokePath()
        case 0x1D13E...0x1D141: // eighth and shorter: slanted stem with one dot+hook per flag
            let flags = Int(code - 0x1D13E) + 1
            ctx.beginPath()
            ctx.move(to: CGPoint(x: x + 3 * u, y: y - 6 * u))
            ctx.addLine(to: CGPoint(x: x - 1 * u, y: y + 7 * u))
            ctx.strokePath()
            for i in 0..<flags {
                let fy = y - 6 * u + CGFloat(i) * 4 * u
                let fx = x + 3 * u - CGFloat(i) * 1.2 * u
                ctx.fillEllipse(in: CGRect(x: fx - 5.5 * u, y: fy - 1 * u, width: 3 * u, height: 3 * u))
                ctx.beginPath()
                ctx.move(to: CGPoint(x: fx - 4 * u, y: fy + 1.5 * u))
                ctx.addQuadCurve(to: CGPoint(x: fx, y: fy), control: CGPoint(x: fx - 1.5 * u, y: fy + 2 * u))
                ctx.strokePath()
            }
        case 0x1D10C: // coda: circle with cross
            ctx.strokeEllipse(in: CGRect(x: x - 5 * u, y: y - 6 * u, width: 10 * u, height: 12 * u))
            ctx.strokeLineSegments(between: [CGPoint(x: x - 8 * u, y: y), CGPoint(x: x + 8 * u, y: y),
                                             CGPoint(x: x, y: y - 9 * u), CGPoint(x: x, y: y + 9 * u)])
        default: // segno and anything else: an S with a slash
            let l = ctLine("S", size: size * 0.9, bold: true, role: .ink)
            place(l, x: x, y: y, anchor: .center, knockout: false, size: size * 0.9, in: ctx)
            ctx.strokeLineSegments(between: [CGPoint(x: x - 6 * u, y: y + 7 * u), CGPoint(x: x + 6 * u, y: y - 7 * u)])
        }
        ctx.setLineCap(.butt)
    }

    private func place(_ l: CTLine, x: CGFloat, y: CGFloat, anchor: StringHubKit.Anchor, knockout: Bool, size: CGFloat, in ctx: CGContext) {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(l, &ascent, &descent, &leading))
        let x0: CGFloat = switch anchor { case .center: x - w / 2; case .left: x; case .right: x - w }
        // Optical centre of digits: cap height, not ascent + descent.
        let cap = size * 0.71
        let baseline = y + cap / 2
        if knockout {
            ctx.setFillColor(Tokens.notationKnockout.nsColor.cgColor)
            ctx.fill(CGRect(x: x0 - 2, y: y - cap / 2 - 1, width: w + 4, height: cap + 2))
        }
        ctx.textPosition = CGPoint(x: x0, y: baseline)
        CTLineDraw(l, ctx)
    }

    // MARK: Cursor

    func showCursor(_ c: CursorInfo?, reduceMotion: Bool) {
        guard let c else {
            [band, bandTab, line].forEach { $0.isHidden = true }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let top = CGFloat(c.top), h = CGFloat(c.bottom - c.top)
        // Just the playhead: a slightly heavier line, no tinted box over the beat.
        let lx = reduceMotion ? CGFloat(c.bandX) : CGFloat(c.x)
        line.frame = CGRect(x: lx - 1.5, y: top - 2, width: 3, height: h + 4)
        line.cornerRadius = 1.5
        [band, bandTab].forEach { $0.isHidden = true }
        line.isHidden = false
        CATransaction.commit()
        setAccessibilityValue(store?.barLabel)
    }

    func showLoop(_ rects: [CGRect]) {
        while loopLayers.count < rects.count {
            let l = CALayer()
            l.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
            layer?.insertSublayer(l, below: band)
            loopLayers.append(l)
        }
        applyColors()
        for (i, l) in loopLayers.enumerated() {
            l.isHidden = i >= rects.count
            if i < rects.count { l.frame = rects[i] }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let s = store?.document?.secondsAtPoint(x: Float(p.x), y: Float(p.y)) {
            store?.seek(s)
        }
        window?.makeFirstResponder(self)
    }
}

/// Scroll view + document + display link (only while playing: zero CPU when paused).
public final class TabCanvasNSView: NSScrollView {
    let doc = TabDocumentView(frame: .zero)
    var store: HubStore?
    private var key = ""
    private var link: CADisplayLink?
    private var lastLoopKey = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        documentView = doc
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        drawsBackground = true
        backgroundColor = Tokens.surfaceCanvas.nsColor
        borderType = .noBorder
        NotificationCenter.default.addObserver(self, selector: #selector(liveScrollStarted(_:)), name: NSScrollView.willStartLiveScrollNotification, object: self)
    }

    required init?(coder: NSCoder) { fatalError() }


    // Scrolling by hand while the song plays stops the view from following the cursor, so the
    // score stays where the user put it (it used to spring back every frame).
    public override func scrollWheel(with event: NSEvent) {
        if store?.isPlaying == true, event.phase != [] || event.momentumPhase == [] {
            userScrolled()
        }
        super.scrollWheel(with: event)
    }

    // Pinch to zoom the score. The layout is redone at each 5 % step (about a millisecond).
    private var pinchStart: Double = 1
    public override func magnify(with event: NSEvent) {
        guard let store else { return super.magnify(with: event) }
        if event.phase == .began { pinchStart = store.zoom }
        pinchStart *= 1 + Double(event.magnification)
        let z = (min(3.0, max(0.5, pinchStart)) * 20).rounded() / 20
        if z != store.zoom { store.zoom = z }
    }

    @objc private func liveScrollStarted(_ n: Notification) {
        if store?.isPlaying == true { userScrolled() }
    }

    private func userScrolled() {
        guard let store, store.followPlayback else { return }
        store.followPlayback = false
        // Stop an animated follow that is still running.
        contentView.setBoundsOrigin(contentView.bounds.origin)
    }

    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    public override func layout() {
        super.layout()
        refresh()
    }

    /// Relayout when anything the layout depends on changed; then place cursor and loop.
    func refresh() {
        guard let store, let document = store.document else { return }
        let width = Float(contentSize.width)
        let k = "\(ObjectIdentifier(document).hashValue)|\(store.shownTracks)|\(store.view)|\(store.mode)|\(store.zoom)|\(store.mode == .page ? Int(width) : 0)"
        if k != key, width > 100 {
            key = k
            doc.store = store
            doc.setLayout(document.layoutTracks(tracks: store.shownTracks.map(UInt32.init), view: store.view, mode: store.mode, width: width, zoom: Float(store.zoom)))
            lastLoopKey = ""
        }
        updateLoop()
        // A seek or a relayout brings the cursor into view; otherwise leave the user's scroll alone.
        let sk = "\(key)|\(store.seekToken)"
        place(store.lastHeard, scroll: sk != lastSeekKey)
        lastSeekKey = sk
        setPlaying(store.isPlaying)
    }

    private var lastSeekKey = ""

    private func updateLoop() {
        guard let store, let d = store.document else { return }
        let lk = "\(key)|\(store.loopOn)|\(store.loopStart ?? -1)|\(store.loopEnd ?? -1)"
        guard lk != lastLoopKey else { return }
        lastLoopKey = lk
        guard store.loopOn, let a = store.loopStart, let b = store.loopEnd,
              let c1 = d.cursorAt(seconds: a + 0.0005), let c2 = d.cursorAt(seconds: max(a, b - 0.0005)),
              let systems = doc.layout?.systems else { doc.showLoop([]); return }
        var rects: [CGRect] = []
        for si in Int(c1.system)...max(Int(c1.system), Int(c2.system)) {
            let s = systems[si]
            let x0 = si == Int(c1.system) ? CGFloat(c1.bandX) : CGFloat(s.x)
            let x1 = si == Int(c2.system) ? CGFloat(c2.bandX + c2.bandW) : CGFloat(s.x + s.width)
            rects.append(CGRect(x: x0, y: CGFloat(s.staffTop) - 6, width: max(2, x1 - x0), height: CGFloat(s.staffBottom - s.staffTop) + 12))
        }
        doc.showLoop(rects)
    }

    func setPlaying(_ on: Bool) {
        if on, link == nil {
            link = FrameRate.link(for: self, target: self, selector: #selector(tick(_:)))
        } else if !on, let l = link {
            l.invalidate()
            link = nil
            place(store?.lastHeard ?? 0, scroll: false)
        }
    }

    private let meter = FrameRate.Meter("tab cursor")

    @objc private func tick(_ l: CADisplayLink) {
        meter.tick(l)
        guard let store else { return }
        place(store.heardPosition(), scroll: store.followPlayback)
        if !store.isPlaying { setPlaying(false) }
    }

    private func place(_ seconds: Double, scroll: Bool) {
        guard let store, let d = store.document else { return }
        let c = d.cursorAt(seconds: seconds)
        doc.showCursor(c, reduceMotion: reduceMotion)
        guard scroll, let c, let s = doc.layout?.systems[Int(c.system)] else { return }
        let visible = contentView.bounds
        var target = visible.origin
        if store.mode == .page {
            let top = CGFloat(s.top) - 24, bottom = CGFloat(s.bottom) + 24
            // Scroll ahead when the playing system reaches the lower part of the view.
            if top < visible.minY || bottom > visible.maxY - visible.height * 0.25 {
                target.y = min(max(0, top), max(0, doc.frame.height - visible.height))
            }
        } else {
            let x = CGFloat(c.x)
            if reduceMotion {
                if x > visible.maxX - visible.width * 0.15 || x < visible.minX { target.x = x - visible.width * 0.1 }
            } else {
                target.x = x - visible.width * 0.3
            }
            target.x = min(max(0, target.x), max(0, doc.frame.width - visible.width))
        }
        guard target != visible.origin else { return }
        if store.mode == .page && !reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Metrics.transition
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                contentView.animator().setBoundsOrigin(target)
            }
        } else {
            contentView.setBoundsOrigin(target)
        }
        reflectScrolledClipView(contentView)
    }
}

/// SwiftUI wrapper. Reads the store properties the layout depends on so SwiftUI calls `update`.
public struct TabCanvas: NSViewRepresentable {
    @Environment(HubStore.self) private var store
    @AppStorage(NotationPrefs.lineOpacityKey) private var lineOpacity = NotationPrefs.defaultLineOpacity

    public init() {}

    public func makeNSView(context: Context) -> TabCanvasNSView {
        let v = TabCanvasNSView(frame: .zero)
        v.store = store
        v.doc.lineOpacity = CGFloat(lineOpacity)
        return v
    }

    public func updateNSView(_ v: TabCanvasNSView, context: Context) {
        _ = (store.shownTracks, store.followPlayback, store.view, store.mode, store.zoom, store.isPlaying, store.loopOn, store.loopStart, store.loopEnd, store.currentBar, store.seekToken, store.document.map(ObjectIdentifier.init))
        v.store = store
        v.doc.lineOpacity = CGFloat(lineOpacity)
        v.refresh()
    }
}
