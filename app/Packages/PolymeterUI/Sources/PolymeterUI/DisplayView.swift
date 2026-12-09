import AppKit
import MetronomeKit
import SwiftUI

/// The instrument's display: dark glass sunk into the body. It draws the
/// rhythm of the section being *heard* (latency-corrected by the engine) and
/// carries the tempo readout, which edits the *selected* section.
struct DisplayView: View {
    @Environment(MetronomeStore.self) private var store
    @Environment(\.finish) private var finish
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("reduceMotionOverride") private var reduceMotionOverride = false
    @AppStorage("stageStyle") private var styleRaw = StageStyle.rings.rawValue

    private var style: StageStyle { StageStyle(rawValue: styleRaw) ?? .rings }

    var body: some View {
        ZStack {
            stage
            .padding(.top, 34)
            .padding(.bottom, style == .rings ? 12 : 64)

            if style == .rings {
                BPMReadout(size: 84)
            }
        }
        .overlay(alignment: .top) { statusBar }
        .overlay(alignment: .bottom) {
            if style == .lanes { BPMReadout(size: 44).padding(.bottom, 8) }
        }
        .overlay(alignment: .bottomLeading) { warning }
        .overlay(alignment: .bottomTrailing) { styleKey }
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(finish.screen))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .animation(.smooth(duration: 0.3), value: style)
    }

    @Environment(\.staticRender) private var staticRender

    /// While playing, the section being heard; otherwise the selected one.
    private var shownSection: SectionModel? {
        if store.isPlaying, let i = store.hearingSectionIndex, i < store.project.sections.count {
            return store.project.sections[i]
        }
        return store.selectedSection
    }

    private var shownIndex: Int {
        if store.isPlaying, let i = store.hearingSectionIndex, i < store.project.sections.count { return i }
        return store.selectedSectionIndex ?? 0
    }

    @ViewBuilder private var stage: some View {
        if let section = shownSection {
            let reduce = systemReduceMotion || reduceMotionOverride
            if staticRender {
                // Image rendering cannot draw AppKit layers: same geometry,
                // drawn with a canvas, without motion.
                let frame = StageFrame(section: section, snapshot: nil, ink: finish.screenInk, dim: finish.screenDim, reduceMotion: reduce)
                switch style {
                case .rings: RingsCanvas(frame: frame)
                case .lanes: LanesCanvas(frame: frame)
                }
            } else {
                LiveStage(
                    spec: StageSpec(section: section, sectionIndex: shownIndex, style: style, ink: finish.screenInk, dim: finish.screenDim, reduceMotion: reduce, showInSilence: store.project.gap.showVisual),
                    playing: store.isPlaying
                )
                .accessibilityHidden(true)
            }
        }
    }

    /// Top line of the display: what is sounding, and where in the program.
    private var statusBar: some View {
        // No timer here: the store publishes bar/repeat only when they change,
        // so nothing in SwiftUI runs per frame during playback.
        let hearing = store.isPlaying ? store.hearingSectionIndex : nil
        let idx = hearing ?? store.selectedSectionIndex ?? 0
        let section = idx < store.project.sections.count ? store.project.sections[idx] : nil
        let gap = store.project.gap
        return HStack(spacing: 8) {
            Circle()
                .fill(store.isPlaying ? finish.signal : finish.screenDim.opacity(0.5))
                .frame(width: 7, height: 7)
            Text(store.isPlaying ? "PLAYING" : "READY")
                .foregroundStyle(store.isPlaying ? finish.screenInk : finish.screenDim)
            if let section {
                Text("\(sectionLetter(idx))  \(section.name.uppercased())")
                    .foregroundStyle(finish.screenInk)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if store.isPlaying {
                if gap.enabled {
                    // Disappearing click: which phase, and which bar of it.
                    let cycle = max(gap.play + gap.mute, 1)
                    let at = store.hearingBar % cycle
                    let silent = at >= gap.play
                    Text(silent ? "SILENT \(at - gap.play + 1)/\(gap.mute)" : "CLICK \(at + 1)/\(gap.play)")
                        .foregroundStyle(silent ? finish.screenInk : finish.signal)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(silent ? finish.screenInk.opacity(0.14) : finish.signal.opacity(0.16))
                        )
                        .accessibilityLabel(silent ? "Silent bars" : "Bars with click")
                }
                Text("BAR \(store.hearingBar + 1)")
                if let section, section.repeats > 1 {
                    Text("REP \(store.hearingRepeat + 1)/\(section.repeats)")
                }
            } else if let section {
                Text("BAR OF \(section.bar)   ×\(section.repeats)")
            }
        }
        .font(Face.silk(10))
        .tracking(1.3)
        .foregroundStyle(finish.screenDim)
        .padding(.horizontal, 16)
        .padding(.top, 13)
    }

    @ViewBuilder private var warning: some View {
        if let m = store.message {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(m).lineLimit(2)
            }
            .font(Face.silk(10))
            .foregroundStyle(Color(hex: 0xFFC83C))
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
            .frame(maxWidth: 420, alignment: .leading)
            .accessibilityLabel("Notice: \(m)")
        }
    }

    private var styleKey: some View {
        Button {
            styleRaw = (style == .rings ? StageStyle.lanes : .rings).rawValue
        } label: {
            Image(systemName: style == .rings ? "line.3.horizontal" : "circle.circle")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(finish.screenDim)
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(8)
        .help(style == .rings ? "Show as lanes" : "Show as rings")
        .accessibilityLabel(style == .rings ? "Show as lanes" : "Show as rings")
    }
}

func sectionLetter(_ index: Int) -> String {
    let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    return index < letters.count ? String(letters[index]) : "\(index + 1)"
}

// MARK: Tempo readout and manual entry

/// Big numerals. Click to type a tempo: Return confirms, Esc or the ⓧ button
/// cancels and restores the old value, a click anywhere else confirms.
struct BPMReadout: View {
    @Environment(MetronomeStore.self) private var store
    @Environment(\.finish) private var finish
    var size: CGFloat
    @ViewState private var editing = false
    @ViewState private var draft = ""
    @ViewState private var fieldFrame = CGRect.zero
    @ViewState private var monitor = OutsideClickMonitor()
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: size * 0.02) {
            if editing { editor } else { readout }
            caption
        }
        .onDisappear { monitor.stop() }
    }

    private var caption: some View {
        let editingOther = store.isPlaying && store.hearingSectionIndex != nil
            && store.hearingSectionIndex != store.selectedSectionIndex
        return Text(editingOther ? "BPM · SECTION \(sectionLetter(store.selectedSectionIndex ?? 0))" : "BPM")
            .font(Face.silk(max(size * 0.14, 9)))
            .tracking(2)
            .foregroundStyle(editingOther ? finish.signal : finish.screenDim)
    }

    @ViewBuilder private var readout: some View {
        Button(action: begin) {
            Group {
                switch store.selectedSection?.tempo {
                case .ramp(let f, let t):
                    HStack(spacing: size * 0.08) {
                        Text("\(f)")
                        Image(systemName: "arrow.right").font(.system(size: size * 0.3, weight: .heavy))
                        Text("\(t)").foregroundStyle(finish.screenDim)
                    }
                    .font(Face.numeral(size * 0.62))
                default:
                    Text("\(store.bpm)")
                        .font(Face.numeral(size))
                        .contentTransition(.numericText(value: Double(store.bpm)))
                }
            }
            .foregroundStyle(finish.screenInk)
            .animation(.snappy(duration: 0.18), value: store.bpm)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Click to type the tempo")
        .accessibilityLabel("Tempo")
        .accessibilityValue("\(store.bpm) beats per minute")
        .accessibilityHint("Activate to type the tempo")
    }

    private var editor: some View {
        HStack(spacing: size * 0.06) {
            TextField("", text: $draft)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(Face.numeral(size * 0.8))
                .foregroundStyle(finish.screenInk)
                .frame(width: size * 1.75)
                .focused($fieldFocused)
                .onChange(of: draft) { _, v in
                    // Whole numbers only, at most three digits.
                    let digits = String(v.filter(\.isNumber).prefix(3))
                    if digits != v { draft = digits }
                }
                .onSubmit { finishEditing(commit: true) }
                .onExitCommand { finishEditing(commit: false) }
                .accessibilityLabel("Tempo in beats per minute")

            Button {
                finishEditing(commit: false)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: max(size * 0.3, 16)))
                    .foregroundStyle(finish.screenDim)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Cancel (Esc)")
            .accessibilityLabel("Cancel")
        }
        .padding(.leading, size * 0.36)   // balances the ⓧ so the digits stay centred
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                .fill(finish.screenInk.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                        .strokeBorder(finish.signal, lineWidth: 1.5)
                )
        )
        .background(
            GeometryReader { g in
                Color.clear
                    .onAppear { fieldFrame = g.frame(in: .global) }
                    .onChange(of: g.frame(in: .global)) { _, f in fieldFrame = f }
            }
        )
    }

    private func begin() {
        draft = "\(store.bpm)"
        editing = true
        fieldFocused = true
        monitor.start { point in
            // A click outside the entry box confirms what was typed.
            if !fieldFrame.insetBy(dx: -6, dy: -6).contains(point) { finishEditing(commit: true) }
        }
    }

    private func finishEditing(commit: Bool) {
        guard editing else { return }
        editing = false
        fieldFocused = false
        monitor.stop()
        if commit, let v = Int(draft), v > 0 { store.bpm = v }
    }
}

/// Reports mouse-downs in window coordinates (top-left origin, like SwiftUI's
/// global space) while active, without consuming them.
@MainActor
final class OutsideClickMonitor {
    private var token: Any?

    func start(_ handler: @escaping @MainActor (CGPoint) -> Void) {
        stop()
        token = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            let p = event.locationInWindow
            MainActor.assumeIsolated {
                if let window = NSApp.keyWindow, let content = window.contentView {
                    handler(CGPoint(x: p.x, y: content.bounds.height - p.y))
                }
            }
            return event
        }
    }

    func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }
}

// MARK: Drawing

/// Everything a canvas needs, as plain values (Canvas closures are not
/// main-actor isolated, so they must not touch the store).
struct StageFrame {
    var section: SectionModel
    var snapshot: TransportSnapshot?
    var ink: Color
    var dim: Color
    var reduceMotion: Bool

    func color(_ layer: LayerModel) -> Color { Lamp.color(layer.colorIndex) }

    func phase(_ i: Int) -> LayerPhase? {
        guard let s = snapshot, s.playing, i < s.layers.count, s.layers[i].active else { return nil }
        return s.layers[i]
    }
}

private func markerRadius(for accent: AccentLevel) -> CGFloat { stageMarkerRadius(accent) }

private func markerAlpha(for accent: AccentLevel) -> Double { stageMarkerAlpha(accent) }

/// Concentric rhythm rings: one per layer, pulses evenly spaced, a polygon
/// through the main pulses so the 3-against-4 geometry is visible.
struct RingsCanvas: View {
    let frame: StageFrame

    var body: some View {
        Canvas { ctx, size in
            let layers = frame.section.layers
            guard !layers.isEmpty else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = max(min(size.width, size.height) / 2 - 14, 60)
            let inner = max(outer * 0.52, min(outer, 78))
            let gap = layers.count > 1 ? (outer - inner) / CGFloat(layers.count - 1) : 0

            for (i, layer) in layers.enumerated() {
                let r = layers.count > 1 ? outer - CGFloat(i) * gap : outer
                let color = frame.color(layer)
                let live = frame.phase(i)
                let dim = layer.muted ? 0.3 : 1.0
                let per = max(layer.pulses * layer.subdiv, 1)

                func point(_ k: Double, _ rad: CGFloat) -> CGPoint {
                    let a = -Double.pi / 2 + 2 * Double.pi * k / Double(per)
                    return CGPoint(x: center.x + rad * cos(a), y: center.y + rad * sin(a))
                }

                ctx.stroke(
                    Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)),
                    with: .color(color.opacity(0.22 * dim)), lineWidth: 1.5
                )

                if layer.pulses >= 3 {
                    var poly = Path()
                    for p in 0..<layer.pulses {
                        let pt = point(Double(p * layer.subdiv), r)
                        p == 0 ? poly.move(to: pt) : poly.addLine(to: pt)
                    }
                    poly.closeSubpath()
                    ctx.stroke(poly, with: .color(color.opacity(0.30 * dim)), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                } else if layer.pulses == 2 {
                    var line = Path()
                    line.move(to: point(0, r))
                    line.addLine(to: point(Double(layer.subdiv), r))
                    ctx.stroke(line, with: .color(color.opacity(0.30 * dim)), lineWidth: 1.5)
                }

                if let live {
                    let head = Double(live.cyclePhase)
                    var arc = Path()
                    arc.addArc(
                        center: center, radius: r,
                        startAngle: .radians(-Double.pi / 2 + 2 * Double.pi * (head - 0.08)),
                        endAngle: .radians(-Double.pi / 2 + 2 * Double.pi * head),
                        clockwise: false
                    )
                    ctx.stroke(arc, with: .color(color.opacity(0.7 * dim)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                }

                for k in 0..<per {
                    let isPulse = k % layer.subdiv == 0
                    let accent = layer.level(k)
                    var rad = isPulse ? markerRadius(for: accent) : max(markerRadius(for: accent) * 0.6, 1.8)
                    var alpha = markerAlpha(for: accent) * dim
                    if let live, Int(live.pulse) * layer.subdiv + Int(live.sub) == k {
                        if frame.reduceMotion {
                            alpha = 1
                        } else {
                            let decay = exp(-Double(live.sinceClick) / 0.16)
                            rad += 4 * decay
                            alpha = max(alpha, 0.5 + 0.5 * decay)
                        }
                    }
                    let c = point(Double(k), r)
                    if accent == .silent {
                        ctx.stroke(
                            Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: 2 * rad, height: 2 * rad)),
                            with: .color(color.opacity(0.45 * dim)), lineWidth: 1.2
                        )
                    } else {
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: 2 * rad, height: 2 * rad)),
                            with: .color(color.opacity(alpha))
                        )
                    }
                }

                if let live {
                    let c = point(Double(live.cyclePhase) * Double(per), r)
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)),
                        with: .color(frame.ink.opacity(0.95 * dim))
                    )
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Linear alternative: one lane per layer, cycle runs left to right.
struct LanesCanvas: View {
    let frame: StageFrame

    var body: some View {
        Canvas { ctx, size in
            let layers = frame.section.layers
            guard !layers.isEmpty else { return }
            let left: CGFloat = 118, right: CGFloat = 30
            let laneH = min(size.height / CGFloat(layers.count), 58)
            let width = size.width - left - right
            let y0 = (size.height - laneH * CGFloat(layers.count)) / 2

            for (i, layer) in layers.enumerated() {
                let color = frame.color(layer)
                let live = frame.phase(i)
                let dim = layer.muted ? 0.3 : 1.0
                let y = y0 + laneH * (CGFloat(i) + 0.5)
                let per = max(layer.pulses * layer.subdiv, 1)

                ctx.draw(
                    Text((layer.name.isEmpty ? "Capa \(i + 1)" : layer.name).uppercased())
                        .font(Face.silk(10))
                        .foregroundStyle(color.opacity(dim)),
                    at: CGPoint(x: left - 14, y: y - 7), anchor: .trailing
                )
                ctx.draw(
                    Text(layer.subdiv > 1 ? "\(layer.pulses) × \(layer.subdiv)" : "\(layer.pulses)")
                        .font(Face.silk(9))
                        .foregroundStyle(frame.dim),
                    at: CGPoint(x: left - 14, y: y + 7), anchor: .trailing
                )

                var base = Path()
                base.move(to: CGPoint(x: left, y: y))
                base.addLine(to: CGPoint(x: left + width, y: y))
                ctx.stroke(base, with: .color(color.opacity(0.25 * dim)), lineWidth: 1.5)

                for k in 0..<per {
                    let isPulse = k % layer.subdiv == 0
                    let accent = layer.level(k)
                    var rad = isPulse ? markerRadius(for: accent) : max(markerRadius(for: accent) * 0.6, 1.8)
                    var alpha = markerAlpha(for: accent) * dim
                    if let live, Int(live.pulse) * layer.subdiv + Int(live.sub) == k {
                        let decay = frame.reduceMotion ? 0 : exp(-Double(live.sinceClick) / 0.16)
                        rad += 4 * decay
                        alpha = frame.reduceMotion ? 1 : max(alpha, 0.5 + 0.5 * decay)
                    }
                    let x = left + width * CGFloat(k) / CGFloat(per)
                    if accent == .silent {
                        ctx.stroke(
                            Path(ellipseIn: CGRect(x: x - rad, y: y - rad, width: 2 * rad, height: 2 * rad)),
                            with: .color(color.opacity(0.45 * dim)), lineWidth: 1.2
                        )
                    } else {
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: x - rad, y: y - rad, width: 2 * rad, height: 2 * rad)),
                            with: .color(color.opacity(alpha))
                        )
                    }
                }
                var end = Path()
                end.move(to: CGPoint(x: left + width, y: y - 7))
                end.addLine(to: CGPoint(x: left + width, y: y + 7))
                ctx.stroke(end, with: .color(color.opacity(0.3 * dim)), lineWidth: 1.5)

                if let live {
                    let x = left + width * CGFloat(live.cyclePhase)
                    var head = Path()
                    head.move(to: CGPoint(x: x, y: y - laneH * 0.4))
                    head.addLine(to: CGPoint(x: x, y: y + laneH * 0.4))
                    ctx.stroke(head, with: .color(frame.ink.opacity(0.9 * dim)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
