import AppKit
import AudioCore
import StringHubDesign
import SwiftUI

/// The tuner as a full module (Afinador's engine, Stringed Hands's face): a large dial with coloured
/// zones, one coloured peg per string, and the settings in a side card.
/// Everything that moves with the signal (needle, note, cents, Hz) lives in Core Animation, so the
/// SwiftUI tree only redraws when a string is locked or finished.
/// Keys follow Afinador: ← → string, Space lock, ↑ ↓ semitone, R reference tone, M mode.
struct TunerModule: View {
    @Environment(SessionStore.self) private var s
    @FocusState private var focused: Bool
    @State private var toneOn = false
    private var t: TunerEngine { s.tuner }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                HStack(alignment: .top, spacing: 18) {
                    TunerCard {
                        TunerDial(tuner: t).frame(height: 340).accessibilityHidden(true)
                        reading
                    }
                    .frame(maxWidth: .infinity)
                    settings.frame(width: 300)
                }
                strings
                if t.permission == .denied {
                    TunerCard {
                        HubLabel("Stringed Hands has no microphone access. Turn it on in System Settings › Privacy & Security › Microphone.", icon: "mic.slash")
                            .font(.hub(TypeScale.body)).foregroundStyle(Tokens.statusDanger.color)
                    }
                } else if let e = t.errorMessage {
                    TunerCard { Text(e).font(.hub(TypeScale.body)).foregroundStyle(Tokens.statusDanger.color) }
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Tokens.surfaceCanvas.color)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { s.acquireInput("tuner"); focused = true; toneOn = t.referenceTone.isPlaying }
        .onDisappear {
            if t.referenceTone.isPlaying { t.toggleReferenceTone() }
            s.releaseInput("tuner")
        }
        .onKeyPress(phases: .down) { handleKey($0) }
        .onChange(of: t.session.isInTune) { _, inTune in
            guard inTune, let n = t.noteName else { return }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "\(n.replacingOccurrences(of: "#", with: " sharp")), in tune",
                                            .priority: NSAccessibilityPriorityLevel.low.rawValue])
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Text("Tuner").font(.hub(28, .semibold))
            HStack(spacing: 6) {
                Circle().fill(t.isRunning ? Tokens.statusOK.color : Tokens.inkMuted.color).frame(width: 7, height: 7)
                Text(t.isRunning ? "Listening" : "Paused").font(.hub(12, .medium))
            }
            .foregroundStyle(t.isRunning ? Tokens.statusOK.color : Tokens.inkMuted.color)
            .padding(.horizontal, 10).frame(height: 24)
            .background((t.isRunning ? Tokens.statusOK.color : Tokens.inkMuted.color).opacity(0.12), in: Capsule())
            Spacer()
            Picker("Instrument", selection: Binding(get: { t.instrument }, set: { t.instrument = $0 })) {
                ForEach(Instrument.allCases, id: \.self) { Text(instrumentName($0)).tag($0) }
            }
            .fixedSize()
            Picker("Tuning", selection: Binding(get: { t.tuningID }, set: { t.tuningID = $0 })) {
                ForEach(t.availableTunings, id: \.id) { Text($0.name).tag($0.id) }
            }
            .fixedSize()
        }
        .font(.hub(TypeScale.small))
    }

    /// The words under the dial: what the tuner is listening for. It changes only with the mode or
    /// the locked string, never with the signal.
    private var reading: some View {
        HStack(spacing: 10) {
            HubIcon(t.mode == .chromatic ? "waveform" : "tuningfork", size: 15).foregroundStyle(Tokens.accentSignal.color)
            Text(target).font(.hub(13, .medium))
            Spacer()
            Text("The needle turns green within ±\(Int(t.session.enterThresholdCents)) cents")
                .font(.hub(12)).foregroundStyle(Tokens.inkMuted.color)
        }
        .padding(.horizontal, 4)
    }

    private var target: String {
        if t.mode == .chromatic { return "Chromatic: any note" }
        if let i = t.session.lockedString { return "Locked on string \(t.session.tuning.strings.count - i) · \(pegName(i))" }
        return "Auto: play any open string"
    }

    // MARK: Settings card

    private var settings: some View {
        TunerCard {
            VStack(alignment: .leading, spacing: 16) {
                section("Mode") {
                    HubSegmented(selection: Binding(get: { t.mode }, set: { t.mode = $0 }),
                                 options: [(TunerMode.preset, "Strings"), (TunerMode.chromatic, "Chromatic")], height: 30)
                }
                section("Transpose") {
                    stepper(value: t.semitoneOffset == 0 ? "0 semitones" : String(format: "%+d semitones", t.semitoneOffset),
                            down: ("Semitone down  ↓", { t.transpose(by: -1) }), up: ("Semitone up  ↑", { t.transpose(by: 1) }))
                }
                section("Reference pitch") {
                    stepper(value: "A4 = \(Int(t.a4)) Hz",
                            down: ("A4 down 1 Hz", { t.a4 = max(415, t.a4 - 1) }), up: ("A4 up 1 Hz", { t.a4 = min(466, t.a4 + 1) }))
                }
                Button {
                    t.toggleReferenceTone()
                    toneOn = t.referenceTone.isPlaying
                } label: {
                    HStack(spacing: 8) {
                        HubIcon(toneOn ? "speaker.wave.3" : "speaker.wave.2", size: 15)
                        Text(toneOn ? "Stop reference tone" : "Play reference tone").font(.hub(13, .semibold))
                        Spacer()
                        Text("R").font(.hub(11, .medium)).padding(.horizontal, 6).frame(height: 18)
                            .background(Tokens.surfaceSubtle.color, in: RoundedRectangle(cornerRadius: 4))
                            .foregroundStyle(Tokens.inkMuted.color)
                    }
                    .padding(.horizontal, 12).frame(height: 38)
                    .foregroundStyle(toneOn ? Tokens.accentOnFill.color : Tokens.accentSignal.color)
                    .background(toneOn ? Tokens.accentSignal.color : Tokens.accentWash.color, in: RoundedRectangle(cornerRadius: Radius.md))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Play the target pitch  R")
                Divider().overlay(Tokens.borderHairline.color)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Keys").font(.hub(11, .medium)).foregroundStyle(Tokens.inkMuted.color)
                    key("← →", "Choose a string")
                    key("Space", "Lock or unlock it")
                    key("↑ ↓", "Transpose a semitone")
                    key("M", "Strings or chromatic")
                }
            }
        }
    }

    // MARK: Strings card

    private var strings: some View {
        let n = t.session.tuning.strings.count
        let done = t.session.doneStrings.count
        return TunerCard {
            HStack {
                Text("Strings").font(.hub(TypeScale.body, .semibold))
                Text(t.session.tuning.name).font(.hub(12)).foregroundStyle(Tokens.inkMuted.color)
                Spacer()
                Text(done == n && n > 0 ? "All strings in tune" : "\(done) of \(n) in tune")
                    .font(.hub(12, .medium)).monospacedDigit()
                    .foregroundStyle(done == n && n > 0 ? Tokens.statusOK.color : Tokens.inkMuted.color)
                ProgressCapsule(value: n == 0 ? 0 : Double(done) / Double(n)).frame(width: 120, height: 6)
            }
            HStack(spacing: 12) {
                autoPeg.frame(maxWidth: .infinity)
                ForEach(Array(t.session.tuning.strings.enumerated()), id: \.offset) { i, _ in
                    StringPeg(name: pegName(i), octave: pegOctave(i), number: n - i, tint: TunerPalette.string(i, of: n),
                              locked: t.mode == .preset && t.session.lockedString == i,
                              detected: t.mode == .preset && t.session.detectedString == i,
                              done: t.session.doneStrings.contains(i)) {
                        t.mode = .preset
                        t.toggleLock(string: i)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var autoPeg: some View {
        let on = t.mode == .preset && t.session.lockedString == nil
        return Button {
            t.mode = .preset
            if let i = t.session.lockedString { t.toggleLock(string: i) }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(on ? Tokens.accentSignal.color : Tokens.accentWash.color)
                    HubIcon("sparkles", size: 20).foregroundStyle(on ? Tokens.accentOnFill.color : Tokens.accentSignal.color)
                }
                .frame(width: 58, height: 58)
                Text("Auto").font(.hub(12, .medium))
                Text("Any string").font(.hub(11)).foregroundStyle(Tokens.inkMuted.color)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Auto, any string")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Pieces

    private func pegName(_ i: Int) -> String {
        let m = t.session.midi(forString: i)
        return NoteMapper.name(noteIndex: ((m % 12) + 12) % 12, naming: t.naming)
    }

    private func pegOctave(_ i: Int) -> Int { Int((Double(t.session.midi(forString: i)) / 12).rounded(.down)) - 1 }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.hub(11, .medium)).foregroundStyle(Tokens.inkMuted.color)
            content()
        }
    }

    private func stepper(value: String, down: (String, () -> Void), up: (String, () -> Void)) -> some View {
        HStack(spacing: 0) {
            stepButton("minus", down.0, action: down.1)
            Text(value).font(.hub(13, .semibold)).monospacedDigit().frame(maxWidth: .infinity)
            stepButton("plus", up.0, action: up.1)
        }
        .frame(height: 34)
        .background(Tokens.surfaceSubtle.color, in: RoundedRectangle(cornerRadius: Radius.md))
    }

    private func stepButton(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HubIcon(icon, size: 13).frame(width: 34, height: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func key(_ k: String, _ what: String) -> some View {
        HStack(spacing: 8) {
            Text(k).font(.hub(11, .medium)).padding(.horizontal, 6).frame(minWidth: 44, minHeight: 18)
                .background(Tokens.surfaceSubtle.color, in: RoundedRectangle(cornerRadius: 4))
            Text(what).font(.hub(12)).foregroundStyle(Tokens.inkMuted.color)
        }
    }

    private func instrumentName(_ i: Instrument) -> String {
        switch i {
        case .guitar5: "Guitar, 5 strings"
        case .guitar6: "Guitar, 6 strings"
        case .guitar7: "Guitar, 7 strings"
        case .guitar8: "Guitar, 8 strings"
        case .bass4: "Bass, 4 strings"
        case .bass5: "Bass, 5 strings"
        case .bass6: "Bass, 6 strings"
        }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isEmpty else { return .ignored }
        switch press.key {
        case .leftArrow: t.selectAdjacentString(-1)
        case .rightArrow: t.selectAdjacentString(1)
        case .space: t.toggleCurrentLock()
        case .upArrow: t.transpose(by: 1)
        case .downArrow: t.transpose(by: -1)
        default:
            switch press.characters.lowercased() {
            case "r": t.toggleReferenceTone(); toneOn = t.referenceTone.isPlaying
            case "m": t.toggleMode()
            default: return .ignored
            }
        }
        return .handled
    }
}

// MARK: - Themed string colors

enum TunerPalette {
    /// One hue per string, low strings warm, high strings cool, so a peg is recognisable at a glance.
    static var hues: [Color] { [
        Tokens.hueRoutines.color, StatsPalette.orange, Tokens.statusWarn.color,
        StatsPalette.green, StatsPalette.aqua, StatsPalette.blue, StatsPalette.violet, StatsPalette.magenta,
    ] }
    static func string(_ i: Int, of n: Int) -> Color { hues[min(hues.count - 1, i * (hues.count - 1) / max(1, n - 1))] }
}

private struct TunerCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tokens.surfaceFloating.color, in: RoundedRectangle(cornerRadius: Radius.lg))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg).strokeBorder(Tokens.borderHairline.color))
    }
}

private struct ProgressCapsule: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Tokens.surfaceSubtle.color)
                Capsule().fill(Tokens.statusOK.color).frame(width: g.size.width * value)
            }
        }
    }
}

private struct StringPeg: View {
    let name: String, octave: Int, number: Int, tint: Color
    let locked: Bool, detected: Bool, done: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(locked ? tint : tint.opacity(0.14))
                    if detected { Circle().strokeBorder(tint, lineWidth: 3) }
                    HStack(alignment: .lastTextBaseline, spacing: 1) {
                        Text(name).font(.display(22, .semibold))
                        Text("\(octave)").font(.display(12, .medium))
                    }
                    .foregroundStyle(locked ? Tokens.accentOnFill.color : tint)
                    if done {
                        HubIcon("checkmark", size: 11).foregroundStyle(Tokens.accentOnFill.color)
                            .frame(width: 20, height: 20)
                            .background(Tokens.statusOK.color, in: Circle())
                            .overlay(Circle().strokeBorder(Tokens.surfaceFloating.color, lineWidth: 2))
                            .offset(x: 21, y: -21)
                    }
                }
                .frame(width: 58, height: 58)
                Text("String \(number)").font(.hub(12, .medium))
                Text(locked ? "Locked" : done ? "In tune" : detected ? "Hearing it" : " ")
                    .font(.hub(11)).foregroundStyle(done ? Tokens.statusOK.color : Tokens.inkMuted.color)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("String \(number), \(name)\(octave)\(done ? ", in tune" : "")\(locked ? ", locked" : "")")
        .accessibilityAddTraits(locked ? .isSelected : [])
    }
}

// MARK: - Dial (Core Animation)

struct TunerDial: NSViewRepresentable {
    let tuner: TunerEngine
    func makeNSView(context: Context) -> TunerDialNSView { TunerDialNSView(frame: .zero) }
    func updateNSView(_ v: TunerDialNSView, context: Context) {
        v.tuner = tuner
        v.active = tuner.isRunning
        v.needsLayout = true
    }
}

/// A 200° dial from −50 to +50 cents: red beyond ±20, amber to ±5, green in the middle. The needle
/// eases toward the reading; the note, octave, cents and Hz are text layers in the centre.
final class TunerDialNSView: LiveLayerView {
    weak var tuner: TunerEngine?
    private let track = CAShapeLayer()
    private let zones = [CAShapeLayer(), CAShapeLayer(), CAShapeLayer(), CAShapeLayer(), CAShapeLayer()]
    private let ticks = CAShapeLayer()
    private let glow = CAShapeLayer()
    private let needle = CAShapeLayer()
    private let hub = CAShapeLayer()
    private let note = CATextLayer()
    private let octave = CATextLayer()
    private let cents = CATextLayer()
    private let hertz = CATextLayer()
    private var labels: [CATextLayer] = []
    private var shown = 0.0
    private var hasReading = false

    private static let span = 100.0 // degrees each side of vertical

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.addSublayer(track)
        zones.forEach { layer?.addSublayer($0) }
        [ticks, glow].forEach { layer?.addSublayer($0) }
        for v in [-50, -25, 0, 25, 50] {
            let l = CATextLayer()
            l.string = v == 0 ? "0" : String(format: "%+d", v)
            l.alignmentMode = .center
            labels.append(l)
            layer?.addSublayer(l)
        }
        [note, octave, cents, hertz].forEach { $0.alignmentMode = .center; layer?.addSublayer($0) }
        octave.alignmentMode = .left
        [needle, hub].forEach { layer?.addSublayer($0) }
        colorsChanged()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let s = window?.backingScaleFactor ?? 2
        ([note, octave, cents, hertz] + labels).forEach { $0.contentsScale = s }
    }

    override func colorsChanged() {
        let s = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        track.strokeColor = Tokens.surfaceSubtle.nsColor.cgColor
        track.fillColor = nil
        track.lineCap = .round
        let zoneColors: [(Token, CGFloat)] = [(Tokens.statusDanger, 0.55), (Tokens.statusWarn, 0.6), (Tokens.statusOK, 0.9), (Tokens.statusWarn, 0.6), (Tokens.statusDanger, 0.55)]
        for (z, c) in zip(zones, zoneColors) {
            z.strokeColor = c.0.nsColor.withAlphaComponent(c.1).cgColor
            z.fillColor = nil
        }
        ticks.strokeColor = Tokens.inkMuted.nsColor.cgColor
        ticks.lineWidth = 1.5
        ticks.lineCap = .round
        glow.fillColor = Tokens.statusOK.nsColor.withAlphaComponent(0.13).cgColor
        hub.fillColor = Tokens.inkPrimary.nsColor.cgColor
        needle.lineWidth = 4
        needle.lineCap = .round
        needle.fillColor = nil
        for l in labels {
            l.font = HubFonts.nsFont(HubFonts.ui, size: 12, weight: .medium)
            l.fontSize = 12
            l.foregroundColor = Tokens.inkMuted.nsColor.cgColor
            l.contentsScale = s
        }
        note.font = HubFonts.nsFont(HubFonts.display, size: 92, weight: .semibold)
        note.fontSize = 92
        octave.font = HubFonts.nsFont(HubFonts.display, size: 32, weight: .medium)
        octave.fontSize = 32
        octave.foregroundColor = Tokens.inkMuted.nsColor.cgColor
        cents.font = HubFonts.nsFont(HubFonts.display, size: 20, weight: .semibold)
        cents.fontSize = 20
        hertz.font = HubFonts.nsFont(HubFonts.ui, size: 13, weight: .regular)
        hertz.fontSize = 13
        hertz.foregroundColor = Tokens.inkMuted.nsColor.cgColor
        [note, octave, cents, hertz].forEach { $0.contentsScale = s }
        frameUpdate()
    }

    private var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.height - 70) }
    private var radius: CGFloat { max(40, min(bounds.width / 2 - 30, bounds.height - 100)) }

    /// A point on the dial for `c` cents at distance `r` from the centre (view is flipped: y grows down).
    private func point(_ c: Double, _ r: CGFloat) -> CGPoint {
        let a = (max(-50, min(50, c)) / 50) * Self.span * .pi / 180
        return CGPoint(x: center.x + r * CGFloat(sin(a)), y: center.y - r * CGFloat(cos(a)))
    }

    private func arc(_ from: Double, _ to: Double, _ r: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let steps = max(2, Int(abs(to - from) * 2))
        for i in 0...steps {
            let c = from + (to - from) * Double(i) / Double(steps)
            i == 0 ? p.move(to: point(c, r)) : p.addLine(to: point(c, r))
        }
        return p
    }

    override func frameUpdate() {
        guard bounds.width > 0 else { return }
        let r = radius
        let w: CGFloat = 18
        track.lineWidth = w + 6
        track.path = arc(-50, 50, r)
        let bounds5: [(Double, Double)] = [(-50, -20), (-20, -5), (-5, 5), (5, 20), (20, 50)]
        for (z, b) in zip(zones, bounds5) { z.lineWidth = w; z.path = arc(b.0 + 0.4, b.1 - 0.4, r) }

        let t = CGMutablePath()
        for c in stride(from: -50.0, through: 50.0, by: 5.0) {
            let long = Int(c) % 25 == 0
            t.move(to: point(c, r - w / 2 - 6))
            t.addLine(to: point(c, r - w / 2 - (long ? 18 : 11)))
        }
        ticks.path = t
        for (l, v) in zip(labels, [-50.0, -25, 0, 25, 50]) {
            let p = point(v, r + w / 2 + 16)
            l.frame = CGRect(x: p.x - 20, y: p.y - 8, width: 40, height: 16)
        }

        // Reading.
        let s = tuner?.session
        let reading = s?.cents
        let inTune = s?.isInTune == true
        if let c = reading {
            shown += (max(-50, min(50, c)) - shown) * (hasReading ? 0.35 : 1)
            hasReading = true
        } else {
            shown += (0 - shown) * 0.2
            hasReading = false
        }
        let tint: Token = reading == nil ? Tokens.inkMuted : inTune ? Tokens.statusOK : abs(reading!) <= 20 ? Tokens.statusWarn : Tokens.statusDanger
        let n = CGMutablePath()
        n.move(to: point(shown, 16))
        n.addLine(to: point(shown, r - 4))
        needle.path = n
        needle.strokeColor = tint.nsColor.withAlphaComponent(reading == nil ? 0.35 : 1).cgColor
        hub.path = CGPath(ellipseIn: CGRect(x: center.x - 9, y: center.y - 9, width: 18, height: 18), transform: nil)
        hub.fillColor = tint.nsColor.withAlphaComponent(reading == nil ? 0.5 : 1).cgColor

        let name = tuner?.noteName
        note.string = name ?? ""
        note.foregroundColor = (inTune ? Tokens.statusOK : name == nil ? Tokens.inkMuted : Tokens.inkPrimary).nsColor.cgColor
        let noteW = max(70, (name.map { CGFloat($0.count) } ?? 1) * 58)
        let noteY = center.y - r * 0.62
        note.frame = CGRect(x: center.x - noteW / 2, y: noteY - 56, width: noteW, height: 110)
        octave.string = name != nil ? s?.octave.map(String.init) ?? "" : ""
        octave.frame = CGRect(x: center.x + noteW / 2 - 2, y: noteY - 2, width: 40, height: 40)
        glow.path = CGPath(ellipseIn: CGRect(x: center.x - r * 0.42, y: noteY - r * 0.42, width: r * 0.84, height: r * 0.84), transform: nil)
        glow.opacity = inTune ? 1 : 0

        if let c = reading {
            let v = Int(c.rounded())
            cents.string = inTune ? "In tune" : v < 0 ? "\(-v) ct flat · tune up" : "\(v) ct sharp · tune down"
        } else {
            cents.string = tuner?.isRunning == true ? "Play a string" : "Tuner paused"
        }
        cents.foregroundColor = tint.nsColor.cgColor
        cents.frame = CGRect(x: center.x - 200, y: center.y + 18, width: 400, height: 26)
        hertz.string = s?.frequency.map { String(format: "%.1f Hz", $0) } ?? " "
        hertz.frame = CGRect(x: center.x - 100, y: center.y + 46, width: 200, height: 18)
    }

    override func shouldKeepRunning() -> Bool { tuner?.isRunning == true }
}
