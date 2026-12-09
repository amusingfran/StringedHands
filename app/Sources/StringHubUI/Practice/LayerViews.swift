import AppKit
import AudioCore
import MetronomeKit
import QuartzCore
import StringHubDesign
import SwiftUI

/// Base for the small Core Animation readouts: a display link that runs only while `active`.
@MainActor
class LiveLayerView: NSView {
    private var link: CADisplayLink?
    var active = false {
        didSet {
            guard active != oldValue else { return }
            if active, link == nil {
                link = FrameRate.link(for: self, target: self, selector: #selector(step(_:)))
            } else if !active {
                link?.invalidate()
                link = nil
                frameUpdate()
            }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged), name: .studioThemeChanged, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func viewDidChangeEffectiveAppearance() { themeChanged() }
    @objc private func themeChanged() { effectiveAppearance.performAsCurrentDrawingAppearance { colorsChanged() } }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameUpdate()
        CATransaction.commit()
    }

    private lazy var meter = FrameRate.Meter(String(describing: type(of: self)))

    @objc private func step(_ l: CADisplayLink) {
        meter.tick(l)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameUpdate()
        CATransaction.commit()
        if !shouldKeepRunning() { active = false }
    }

    func frameUpdate() {}
    func colorsChanged() {}
    func shouldKeepRunning() -> Bool { true }
}

// MARK: Metronome pulse (session bar)

/// A 6 pt square that lights on each beat and fades over the beat.
final class PulseNSView: LiveLayerView {
    weak var store: MetronomeStore?
    private let dot = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.addSublayer(dot)
        colorsChanged()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func colorsChanged() { dot.backgroundColor = Tokens.accentPrimary.nsColor.cgColor }

    override func frameUpdate() {
        dot.frame = CGRect(x: (bounds.width - 6) / 2, y: (bounds.height - 6) / 2, width: 6, height: 6)
        guard active, let snap = store?.frameSnapshot(), snap.playing, let l = snap.layers.first, l.active else {
            dot.opacity = store?.isPlaying == true ? 0.25 : 0
            return
        }
        let strong = l.accent == .strong
        dot.opacity = Float(max(0.25, 1 - Double(l.phase) * 1.4)) * (strong ? 1 : 0.8)
    }

    override func shouldKeepRunning() -> Bool { store?.isPlaying == true }
}

struct MetronomePulse: NSViewRepresentable {
    let store: MetronomeStore
    let reduceMotion: Bool
    func makeNSView(context: Context) -> PulseNSView { PulseNSView(frame: .zero) }
    func updateNSView(_ v: PulseNSView, context: Context) {
        v.store = store
        v.active = store.isPlaying && !reduceMotion
        v.needsLayout = true
    }
}

// MARK: Accent blocks (metronome popover)

/// One block per pulse: tall filled = accent, medium filled = normal, hollow = silent.
/// The block being heard gets the accent colour while the metronome plays.
final class AccentNSView: LiveLayerView {
    weak var store: MetronomeStore?
    var pattern: [AccentLevel] = [] { didSet { if pattern != oldValue { rebuild() } } }
    var onTap: ((Int) -> Void)?
    private var blocks: [CAShapeLayer] = []

    private func rebuild() {
        blocks.forEach { $0.removeFromSuperlayer() }
        blocks = pattern.map { _ in CAShapeLayer() }
        blocks.forEach { layer?.addSublayer($0) }
        colorsChanged()
        needsLayout = true
    }

    override func colorsChanged() { frameUpdate() }

    override func frameUpdate() {
        guard !pattern.isEmpty else { return }
        let gap: CGFloat = 4
        let w = (bounds.width - gap * CGFloat(pattern.count - 1)) / CGFloat(pattern.count)
        var heard = -1
        if active, let snap = store?.frameSnapshot(), snap.playing, let l = snap.layers.first, l.active { heard = Int(l.pulse) }
        for (i, b) in blocks.enumerated() {
            let lvl = pattern[i]
            let h: CGFloat = lvl == .strong ? bounds.height : (lvl == .normal ? bounds.height * 0.6 : bounds.height * 0.6)
            let r = CGRect(x: CGFloat(i) * (w + gap), y: bounds.height - h, width: w, height: h)
            b.path = CGPath(rect: r.insetBy(dx: 0.75, dy: 0.75), transform: nil)
            let ink = (i == heard ? Tokens.accentPrimary : Tokens.inkPrimary).nsColor.cgColor
            b.lineWidth = 1.5
            b.strokeColor = ink
            b.fillColor = lvl == .silent ? NSColor.clear.cgColor : ink
        }
    }

    override func shouldKeepRunning() -> Bool { store?.isPlaying == true }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard !pattern.isEmpty, bounds.contains(p) else { return }
        onTap?(min(pattern.count - 1, Int(p.x / bounds.width * CGFloat(pattern.count))))
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .group }
}

struct AccentBlocks: NSViewRepresentable {
    let store: MetronomeStore
    let pattern: [AccentLevel]
    let onTap: (Int) -> Void
    func makeNSView(context: Context) -> AccentNSView { AccentNSView(frame: .zero) }
    func updateNSView(_ v: AccentNSView, context: Context) {
        v.store = store
        v.onTap = onTap
        v.pattern = pattern
        v.active = store.isPlaying
        v.needsLayout = true
    }
}

// MARK: Cents scale (tuner popover)

/// −50…+50 ct with a fixed ±2 ct bracket in the centre and a marker for the reading.
final class CentsNSView: LiveLayerView {
    weak var tuner: TunerEngine?
    private let track = CAShapeLayer()
    private let bracket = CAShapeLayer()
    private let ticks = CAShapeLayer()
    private let marker = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        [track, ticks, bracket].forEach { layer?.addSublayer($0) }
        layer?.addSublayer(marker)
        colorsChanged()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func colorsChanged() {
        track.strokeColor = Tokens.notationLine.nsColor.cgColor
        track.lineWidth = 1
        ticks.strokeColor = Tokens.notationLine.nsColor.cgColor
        ticks.lineWidth = 1
        bracket.lineWidth = 2
        bracket.fillColor = NSColor.clear.cgColor
        frameUpdate()
    }

    private func x(_ cents: Double) -> CGFloat { bounds.width / 2 + CGFloat(max(-50, min(50, cents)) / 50) * (bounds.width / 2 - 4) }

    override func frameUpdate() {
        let mid = bounds.height / 2
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: mid))
        p.addLine(to: CGPoint(x: bounds.width, y: mid))
        track.path = p
        let t = CGMutablePath()
        for c in stride(from: -50.0, through: 50.0, by: 10.0) {
            let h: CGFloat = c == 0 ? 0 : (Int(c) % 50 == 0 ? 10 : 6)
            t.move(to: CGPoint(x: x(c), y: mid - h / 2))
            t.addLine(to: CGPoint(x: x(c), y: mid + h / 2))
        }
        ticks.path = t
        let cents = tuner?.session.cents
        let inTune = tuner?.session.isInTune == true
        let b = CGRect(x: x(-2) - 3, y: 4, width: x(2) - x(-2) + 6, height: bounds.height - 8)
        bracket.path = CGPath(rect: b, transform: nil)
        bracket.strokeColor = (inTune ? Tokens.statusOK : Tokens.inkPrimary).nsColor.cgColor
        bracket.fillColor = inTune ? Tokens.statusOK.nsColor.withAlphaComponent(0.25).cgColor : NSColor.clear.cgColor
        if let c = cents {
            marker.isHidden = false
            marker.backgroundColor = (inTune ? Tokens.statusOK : Tokens.accentPrimary).nsColor.cgColor
            marker.frame = CGRect(x: x(c) - 1.5, y: 2, width: 3, height: bounds.height - 4)
        } else {
            marker.isHidden = true
        }
    }

    override func shouldKeepRunning() -> Bool { tuner?.isRunning == true }
}

struct CentsScale: NSViewRepresentable {
    let tuner: TunerEngine
    func makeNSView(context: Context) -> CentsNSView { CentsNSView(frame: .zero) }
    func updateNSView(_ v: CentsNSView, context: Context) {
        v.tuner = tuner
        v.active = tuner.isRunning
        v.needsLayout = true
    }
}

// MARK: Input level (recorder popover, Settings › Audio)

/// Horizontal meter from −60 to 0 dB, a mark at −6 dB and a CLIP box at 0 dB.
final class LevelNSView: LiveLayerView {
    weak var tuner: TunerEngine?
    private let back = CALayer()
    private let bar = CALayer()
    private let mark = CALayer()
    private let clip = CATextLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        [back, bar, mark].forEach { layer?.addSublayer($0) }
        clip.string = "CLIP"
        clip.fontSize = 10
        clip.alignmentMode = .center
        clip.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        clip.borderWidth = 1.5
        layer?.addSublayer(clip)
        colorsChanged()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func colorsChanged() {
        back.backgroundColor = Tokens.surfaceSubtle.nsColor.cgColor
        mark.backgroundColor = Tokens.inkMuted.nsColor.cgColor
        clip.foregroundColor = Tokens.statusDanger.nsColor.cgColor
        clip.borderColor = Tokens.statusDanger.nsColor.cgColor
        frameUpdate()
    }

    private func x(_ db: Float, width: CGFloat) -> CGFloat { CGFloat((max(-60, min(0, db)) + 60) / 60) * width }

    override func frameUpdate() {
        let w = bounds.width - 40
        back.frame = CGRect(x: 0, y: 4, width: w, height: bounds.height - 8)
        let lvl = tuner?.level
        let peak = lvl?.peakDB ?? -120
        bar.backgroundColor = (peak > -6 ? Tokens.statusWarn : Tokens.statusOK).nsColor.cgColor
        bar.frame = CGRect(x: 0, y: 4, width: active ? x(peak, width: w) : 0, height: bounds.height - 8)
        mark.frame = CGRect(x: x(-6, width: w) - 0.5, y: 0, width: 1, height: bounds.height)
        clip.frame = CGRect(x: w + 6, y: (bounds.height - 16) / 2, width: 34, height: 16)
        clip.opacity = lvl?.isClipping == true ? 1 : 0.2
    }

    override func shouldKeepRunning() -> Bool { tuner?.isRunning == true }
}

struct LevelMeter: NSViewRepresentable {
    let tuner: TunerEngine
    func makeNSView(context: Context) -> LevelNSView { LevelNSView(frame: .zero) }
    func updateNSView(_ v: LevelNSView, context: Context) {
        v.tuner = tuner
        v.active = tuner.isRunning
        v.needsLayout = true
    }
}
