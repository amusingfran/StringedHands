import AppKit
import MetronomeKit
import QuartzCore
import SwiftUI

// The parts that move on every display refresh (playheads, flashing markers,
// pad lamps) are plain Core Animation layers driven by a display link, not
// SwiftUI views. Per frame the app only changes a few layer properties and
// the window server composites them, so 120 Hz costs almost no CPU. SwiftUI
// re-evaluating its view graph at 120 Hz cost a quarter of a core.

extension Lamp {
    static func ns(_ index: Int) -> NSColor {
        let h = hex[((index % hex.count) + hex.count) % hex.count]
        return NSColor(
            srgbRed: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255,
            blue: CGFloat(h & 0xFF) / 255, alpha: 1
        )
    }
}

/// Something whose layers change every frame. `tick` and `settle` are called
/// on the animator's queue, never on the main thread.
protocol LightClient: AnyObject, Sendable {
    func tick(_ snap: TransportSnapshot)
    func settle()
}

/// Drives every animated layer from one background queue: one engine
/// snapshot and one Core Animation transaction per display frame. Committing
/// from a background thread matters: a commit on the main thread makes AppKit
/// walk the whole view tree each frame (measured: ~18 % of a core at 120 Hz),
/// while the main thread now stays asleep during playback.
final class LightAnimator: @unchecked Sendable {
    static let shared = LightAnimator()

    private let queue = DispatchQueue(label: "app.polymeter.lights", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var clients: [ObjectIdentifier: LightClient] = [:]
    private var engine: MetronomeEngine?
    private var fps = 60.0

    func add(_ c: LightClient) {
        queue.async { self.clients[ObjectIdentifier(c)] = c }
    }

    func remove(_ c: LightClient) {
        let id = ObjectIdentifier(c)
        queue.async { self.clients[id] = nil }
    }

    /// Start or stop the frame timer. `fps` is the display's refresh rate.
    func setRunning(_ on: Bool, engine: MetronomeEngine?, fps: Double) {
        queue.async { [self] in
            self.engine = engine
            self.fps = max(fps, 30)
            if on, self.timer == nil {
                let t = DispatchSource.makeTimerSource(flags: .strict, queue: self.queue)
                t.schedule(deadline: .now(), repeating: 1 / self.fps, leeway: .nanoseconds(0))
                t.setEventHandler { self.frame() }
                t.resume()
                self.timer = t
            } else if !on, let t = self.timer {
                t.cancel()
                self.timer = nil
                self.transaction { for c in self.clients.values { c.settle() } }
            }
        }
    }

    private func transaction(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
        CATransaction.flush()
    }

    private func frame() {
        guard let snap = engine?.snapshot() else { return }
        transaction {
            for c in clients.values {
                if snap.playing { c.tick(snap) } else { c.settle() }
            }
        }
    }
}

/// Base view: hosts a root layer for a client and tells the animator when to
/// run. All sublayers belong to the client and are only touched under its lock.
@MainActor
class TickingView: NSView {
    weak var store: MetronomeStore?
    var running = false { didSet { if running != oldValue { updateAnimator() } } }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    var client: LightClient? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let client else { return }
        if window != nil { LightAnimator.shared.add(client) } else { LightAnimator.shared.remove(client) }
        updateAnimator()
    }

    private func updateAnimator() {
        guard window != nil else { return }
        let fps = Double(window?.screen?.maximumFramesPerSecond ?? 60)
        LightAnimator.shared.setRunning(running, engine: store?.engineHandle, fps: fps)
    }

    /// Runs `body` with implicit animations off.
    nonisolated static func quietly(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

// MARK: Stage (rings / lanes)

struct StageSpec: Equatable {
    var section: SectionModel
    /// Index of `section` in the program, to match the engine's snapshot.
    var sectionIndex: Int
    var style: StageStyle
    var ink: Color
    var dim: Color
    var reduceMotion: Bool
    /// Keep marking the grid during the silent bars of the disappearing click.
    var showInSilence: Bool
}

/// The display's rhythm drawing, layer-backed.
struct LiveStage: NSViewRepresentable {
    @Environment(MetronomeStore.self) private var store
    var spec: StageSpec
    var playing: Bool

    func makeNSView(context: Context) -> StageLayerView {
        let v = StageLayerView(frame: .zero)
        v.store = store
        return v
    }

    func updateNSView(_ v: StageLayerView, context: Context) {
        v.store = store
        v.spec = spec
        v.running = playing
    }
}

@MainActor
final class StageLayerView: TickingView {
    private let model = StageModel()
    var spec: StageSpec? { didSet { if spec != oldValue { rebuild() } } }
    private var builtSize = CGSize.zero

    override var client: LightClient? { model }

    override func layout() {
        super.layout()
        if bounds.size != builtSize { rebuild() }
    }

    private func rebuild() {
        guard let spec, let root = layer else { return }
        builtSize = bounds.size
        model.rebuild(spec: spec, root: root, size: bounds.size, scale: window?.backingScaleFactor ?? 2)
    }
}

/// Layers and per-frame logic of the stage. Built on the main thread, ticked
/// on the animator queue; `lock` guards everything.
final class StageModel: LightClient, @unchecked Sendable {
    private let lock = NSLock()
    private var spec: StageSpec?

    private struct Track {
        var per: Int
        var subdiv: Int
        var muted: Bool
        var markers: [CALayer]
        var baseAlpha: [Float]
        var halo: CALayer
        var head: CALayer
        var trail: CALayer?
        /// Marker positions (ring: on the circle; lanes: on the line).
        var points: [CGPoint]
        var radius: CGFloat
        var center: CGPoint
        var laneLeft: CGFloat
        var laneWidth: CGFloat
        var laneY: CGFloat
        var lit: Int?
    }

    private var tracks: [Track] = []

    private func markerRadius(_ a: AccentLevel) -> CGFloat { stageMarkerRadius(a) }

    private func markerAlpha(_ a: AccentLevel) -> Float { Float(stageMarkerAlpha(a)) }

    func rebuild(spec: StageSpec, root: CALayer, size: CGSize, scale: CGFloat) {
        lock.lock()
        defer { lock.unlock() }
        self.spec = spec
        TickingView.quietly {
            root.sublayers?.forEach { $0.removeFromSuperlayer() }
            tracks = []
            guard size.width > 20, size.height > 20, !spec.section.layers.isEmpty else { return }
            let ink = NSColor(spec.ink)
            let dimInk = NSColor(spec.dim)
            let layers = spec.section.layers

            // Ring geometry (same as the static canvas used for previews).
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = max(min(size.width, size.height) / 2 - 14, 60)
            let inner = max(outer * 0.52, min(outer, 78))
            let gap = layers.count > 1 ? (outer - inner) / CGFloat(layers.count - 1) : 0
            // Lane geometry.
            let left: CGFloat = 118, right: CGFloat = 30
            let laneH = min(size.height / CGFloat(layers.count), 58)
            let width = size.width - left - right
            let y0 = (size.height - laneH * CGFloat(layers.count)) / 2

            for (i, layer) in layers.enumerated() {
                let color = Lamp.ns(layer.colorIndex)
                let dim: CGFloat = layer.muted ? 0.3 : 1
                let per = max(layer.pulses * layer.subdiv, 1)
                let r = layers.count > 1 ? outer - CGFloat(i) * gap : outer
                let laneY = y0 + laneH * (CGFloat(i) + 0.5)
                var points: [CGPoint] = []
                var trail: CALayer?

                func stroke(_ path: CGPath, _ alpha: CGFloat, _ w: CGFloat) {
                    let s = CAShapeLayer()
                    s.path = path
                    s.fillColor = nil
                    s.strokeColor = color.withAlphaComponent(alpha * dim).cgColor
                    s.lineWidth = w
                    s.lineJoin = .round
                    s.contentsScale = scale
                    root.addSublayer(s)
                }

                if spec.style == .rings {
                    for k in 0..<per {
                        let a = -Double.pi / 2 + 2 * Double.pi * Double(k) / Double(per)
                        points.append(CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a)))
                    }
                    stroke(CGPath(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r), transform: nil), 0.22, 1.5)
                    if layer.pulses >= 2 {
                        let poly = CGMutablePath()
                        for p in 0..<layer.pulses {
                            let pt = points[p * layer.subdiv]
                            p == 0 ? poly.move(to: pt) : poly.addLine(to: pt)
                        }
                        if layer.pulses >= 3 { poly.closeSubpath() }
                        stroke(poly, 0.30, 1.5)
                    }
                    // Trail: an arc ending at angle 0 (top), rotated per frame.
                    let t = CAShapeLayer()
                    let arc = CGMutablePath()
                    arc.addArc(
                        center: .zero, radius: r, startAngle: -.pi / 2 - 2 * .pi * 0.08, endAngle: -.pi / 2,
                        clockwise: false
                    )
                    t.path = arc
                    t.fillColor = nil
                    t.strokeColor = color.withAlphaComponent(0.7 * dim).cgColor
                    t.lineWidth = 3.5
                    t.lineCap = .round
                    t.position = center
                    t.contentsScale = scale
                    t.isHidden = true
                    root.addSublayer(t)
                    trail = t
                } else {
                    for k in 0..<per {
                        points.append(CGPoint(x: left + width * CGFloat(k) / CGFloat(per), y: laneY))
                    }
                    let base = CGMutablePath()
                    base.move(to: CGPoint(x: left, y: laneY))
                    base.addLine(to: CGPoint(x: left + width, y: laneY))
                    stroke(base, 0.25, 1.5)
                    let end = CGMutablePath()
                    end.move(to: CGPoint(x: left + width, y: laneY - 7))
                    end.addLine(to: CGPoint(x: left + width, y: laneY + 7))
                    stroke(end, 0.3, 1.5)
                    // Labels are laid out once here, never per frame.
                    func label(_ s: String, _ c: NSColor, _ fs: CGFloat, _ dy: CGFloat) {
                        let tl = CATextLayer()
                        let font = NSFont.monospacedSystemFont(ofSize: fs, weight: .semibold)
                        tl.string = NSAttributedString(
                            string: s, attributes: [.font: font, .foregroundColor: c, .kern: fs * 0.12]
                        )
                        tl.alignmentMode = .right
                        tl.contentsScale = scale
                        tl.frame = CGRect(x: 0, y: laneY + dy - fs * 0.7, width: left - 14, height: fs * 1.5)
                        root.addSublayer(tl)
                    }
                    label((layer.name.isEmpty ? "Capa \(i + 1)" : layer.name).uppercased(), color.withAlphaComponent(dim), 10, -7)
                    label(layer.subdiv > 1 ? "\(layer.pulses) × \(layer.subdiv)" : "\(layer.pulses)", dimInk, 9, 7)
                }

                // Halo first so it sits under the markers.
                let halo = CALayer()
                halo.bounds = CGRect(x: 0, y: 0, width: 40, height: 40)
                halo.cornerRadius = 20
                halo.backgroundColor = color.cgColor
                halo.opacity = 0
                root.addSublayer(halo)

                var markers: [CALayer] = []
                var alphas: [Float] = []
                for k in 0..<per {
                    let isPulse = k % layer.subdiv == 0
                    let accent = layer.level(k)
                    let rad = isPulse ? markerRadius(accent) : max(markerRadius(accent) * 0.6, 1.8)
                    let m = CALayer()
                    m.bounds = CGRect(x: 0, y: 0, width: 2 * rad, height: 2 * rad)
                    m.cornerRadius = rad
                    m.position = points[k]
                    if accent == .silent {
                        m.borderWidth = 1.2
                        m.borderColor = color.withAlphaComponent(0.45 * dim).cgColor
                        alphas.append(1)
                    } else {
                        m.backgroundColor = color.cgColor
                        alphas.append(markerAlpha(accent) * Float(dim))
                    }
                    m.opacity = alphas[k]
                    root.addSublayer(m)
                    markers.append(m)
                }

                let head = CALayer()
                if spec.style == .rings {
                    head.bounds = CGRect(x: 0, y: 0, width: 7, height: 7)
                    head.cornerRadius = 3.5
                } else {
                    head.bounds = CGRect(x: 0, y: 0, width: 2, height: laneH * 0.8)
                    head.cornerRadius = 1
                }
                head.backgroundColor = ink.withAlphaComponent(0.95 * dim).cgColor
                head.isHidden = true
                root.addSublayer(head)

                tracks.append(Track(
                    per: per, subdiv: layer.subdiv, muted: layer.muted, markers: markers, baseAlpha: alphas,
                    halo: halo, head: head, trail: trail, points: points, radius: r, center: center,
                    laneLeft: left, laneWidth: width, laneY: laneY, lit: nil
                ))
            }
        }
    }

    func settle() {
        lock.lock()
        defer { lock.unlock() }
        rest()
    }

    private func rest() {
        for i in tracks.indices {
            unlight(i)
            tracks[i].head.isHidden = true
            tracks[i].trail?.isHidden = true
        }
    }

    private func unlight(_ i: Int) {
        if let k = tracks[i].lit, k < tracks[i].markers.count {
            tracks[i].markers[k].transform = CATransform3DIdentity
            tracks[i].markers[k].opacity = tracks[i].baseAlpha[k]
        }
        tracks[i].halo.opacity = 0
        tracks[i].lit = nil
    }

    func tick(_ snap: TransportSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        // Only animate the section these layers were built for.
        guard let spec, Int(snap.section) == spec.sectionIndex, !(snap.silent && !spec.showInSilence) else {
            rest()
            return
        }
        for i in tracks.indices {
            guard i < snap.layers.count, snap.layers[i].active else {
                unlight(i)
                tracks[i].head.isHidden = true
                tracks[i].trail?.isHidden = true
                continue
            }
            let p = snap.layers[i]
            let t = tracks[i]
            let phase = Double(p.cyclePhase)
            // Playhead and trail.
            t.head.isHidden = false
            if spec.style == .rings {
                let a = -Double.pi / 2 + 2 * Double.pi * phase
                t.head.position = CGPoint(x: t.center.x + t.radius * cos(a), y: t.center.y + t.radius * sin(a))
                t.trail?.isHidden = false
                t.trail?.transform = CATransform3DMakeRotation(2 * .pi * phase, 0, 0, 1)
            } else {
                t.head.position = CGPoint(x: t.laneLeft + t.laneWidth * phase, y: t.laneY)
            }
            // The marker being heard flashes and decays.
            let k = Int(p.pulse) * t.subdiv + Int(p.sub)
            if t.lit != k { unlight(i) }
            guard k < t.markers.count else { continue }
            tracks[i].lit = k
            let m = t.markers[k]
            if spec.reduceMotion {
                m.opacity = 1
            } else {
                let decay = exp(-Double(p.sinceClick) / 0.16)
                let rad = m.bounds.width / 2
                // A plain size pulse: no glow.
                let s = (rad + 4 * decay) / rad
                m.transform = CATransform3DMakeScale(s, s, 1)
                m.opacity = max(t.baseAlpha[k], Float(0.5 + 0.5 * decay))
            }
        }
    }
}

// MARK: Pattern grid highlight

/// Where each cell of a pattern sits. Shared by the SwiftUI drawing, the
/// click hit-testing and the live highlight so they can never disagree.
struct PatternLayout: Equatable {
    var pulses: Int
    var subdiv: Int
    var size: CGSize

    static let pulseGap: CGFloat = 5
    static let subGap: CGFloat = 1.5
    static let inset: CGFloat = 5

    var cells: Int { max(pulses * subdiv, 1) }

    private var cellWidth: CGFloat {
        let p = CGFloat(max(pulses, 1)), d = CGFloat(max(subdiv, 1))
        let free = size.width - 2 * Self.inset - (p - 1) * Self.pulseGap - p * (d - 1) * Self.subGap
        return max(free / (p * d), 1.5)
    }

    /// Full-height slot of a cell.
    func slot(_ i: Int) -> CGRect {
        let d = max(subdiv, 1)
        let (pulse, sub) = (i / d, i % d)
        let w = cellWidth
        let x = Self.inset + CGFloat(pulse) * (CGFloat(d) * w + CGFloat(d - 1) * Self.subGap + Self.pulseGap)
            + CGFloat(sub) * (w + Self.subGap)
        return CGRect(x: x, y: Self.inset, width: w, height: max(size.height - 2 * Self.inset, 2))
    }

    /// The bar drawn for a cell: its height says its level.
    func bar(_ i: Int, level: AccentLevel) -> CGRect {
        let s = slot(i)
        let h: CGFloat = switch level {
        case .strong: s.height
        case .normal: s.height * 0.55
        case .silent: 2
        }
        return CGRect(x: s.minX, y: s.maxY - h, width: s.width, height: h)
    }

    func cell(at x: CGFloat) -> Int? {
        (0..<cells).min { abs(slot($0).midX - x) < abs(slot($1).midX - x) }
    }
}

struct PadSpec: Equatable {
    var pulses: Int
    var subdiv: Int
    var pattern: [AccentLevel]
    var dimmed: Bool
    var reduceMotion: Bool
    var sectionIndex: Int
    var layerIndex: Int
    var showInSilence: Bool
}

struct LivePads: NSViewRepresentable {
    @Environment(MetronomeStore.self) private var store
    var spec: PadSpec
    var playing: Bool

    func makeNSView(context: Context) -> PadLayerView {
        let v = PadLayerView(frame: .zero)
        v.store = store
        return v
    }

    func updateNSView(_ v: PadLayerView, context: Context) {
        v.store = store
        v.spec = spec
        v.running = playing
    }
}

@MainActor
final class PadLayerView: TickingView {
    private let model = PadModel()
    var spec: PadSpec? { didSet { if spec != oldValue { rebuild() } } }
    private var builtSize = CGSize.zero

    override var client: LightClient? { model }

    // Clicks pass through to the SwiftUI gesture underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        if bounds.size != builtSize { rebuild() }
    }

    private func rebuild() {
        guard let spec, let root = layer else { return }
        builtSize = bounds.size
        model.rebuild(spec: spec, root: root, size: bounds.size)
    }
}

/// One white overlay per cell; the cell being heard is shown and fades.
final class PadModel: LightClient, @unchecked Sendable {
    private let lock = NSLock()
    private var spec: PadSpec?
    private var flashes: [CALayer] = []
    private var lit: Int?

    func rebuild(spec: PadSpec, root: CALayer, size: CGSize) {
        lock.lock()
        defer { lock.unlock() }
        self.spec = spec
        TickingView.quietly {
            root.sublayers?.forEach { $0.removeFromSuperlayer() }
            flashes = []
            lit = nil
            let layout = PatternLayout(pulses: spec.pulses, subdiv: spec.subdiv, size: size)
            for i in 0..<layout.cells {
                let level = i < spec.pattern.count ? spec.pattern[i] : .normal
                let f = CALayer()
                // A silent cell still shows the playhead passing, as a slim mark.
                f.frame = level == .silent ? layout.bar(i, level: .normal).insetBy(dx: 0, dy: 0) : layout.bar(i, level: level)
                f.cornerRadius = min(f.frame.width / 2, 2)
                f.backgroundColor = NSColor.white.cgColor
                f.opacity = 0
                root.addSublayer(f)
                flashes.append(f)
            }
        }
    }

    func settle() {
        lock.lock()
        defer { lock.unlock() }
        dark()
    }

    private func dark() {
        if let k = lit, k < flashes.count { flashes[k].opacity = 0 }
        lit = nil
    }

    func tick(_ snap: TransportSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        guard let spec, Int(snap.section) == spec.sectionIndex,
              spec.layerIndex < snap.layers.count, snap.layers[spec.layerIndex].active,
              !(snap.silent && !spec.showInSilence)
        else {
            dark()
            return
        }
        let p = snap.layers[spec.layerIndex]
        let k = Int(p.pulse) * spec.subdiv + Int(p.sub)
        if lit != k { dark() }
        guard k < flashes.count else { return }
        lit = k
        let silent = k < spec.pattern.count && spec.pattern[k] == .silent
        let flash = spec.reduceMotion ? 1 : exp(-Double(p.sinceClick) / 0.14)
        flashes[k].opacity = Float(flash) * (silent ? 0.25 : 0.9) * (spec.dimmed ? 0.4 : 1)
    }
}

func stageMarkerRadius(_ a: AccentLevel) -> CGFloat {
    switch a {
    case .silent: 2.8
    case .normal: 5.0
    case .strong: 8.0
    }
}

func stageMarkerAlpha(_ a: AccentLevel) -> Double {
    switch a {
    case .silent: 0
    case .normal: 0.8
    case .strong: 1
    }
}
