import AppKit
import AudioCore
import StringHubDesign
import StringHubKit
import SwiftUI

// The tuner popover: a dark pedal-style display (big note, a row of LED segments that light
// around the reading, flat and sharp arrows), round string pegs under it and the tuning below.
// The display stays dark in every theme, like a hardware tuner. The segments move on the display
// link (`TunerLEDView`), not through SwiftUI.

struct TunerPanel: View {
    @Environment(SessionStore.self) private var s
    @Environment(HubStore.self) private var store
    private var t: TunerEngine { s.tuner }

    var body: some View {
        VStack(spacing: 14) {
            display
            pegs
            footer
            if t.permission == .denied {
                Text("No microphone access. Turn it on in System Settings › Privacy & Security › Microphone.")
                    .font(.hub(TypeScale.small)).foregroundStyle(Tokens.statusDanger.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let e = t.errorMessage {
                Text(e).font(.hub(TypeScale.small)).foregroundStyle(Tokens.statusDanger.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 372)
        .onAppear { s.acquireInput("tuner") }
        .onDisappear { s.releaseInput("tuner") }
        .onChange(of: t.session.isInTune) { _, inTune in
            guard inTune, let n = t.noteName else { return }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "\(n.replacingOccurrences(of: "#", with: " sharp")), in tune",
                                            .priority: NSAccessibilityPriorityLevel.low.rawValue])
        }
    }

    // MARK: Display

    private var cents: Double? { t.session.cents }
    private var inTune: Bool { t.session.isInTune }

    private var display: some View {
        VStack(spacing: 10) {
            HStack {
                Text(modeLabel)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(Pedal.dim)
                Spacer()
                Text(t.session.frequency.map { String(format: "%.1f Hz", $0) } ?? "— Hz")
                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(Pedal.dim)
            }
            HStack(spacing: 0) {
                arrow(flat: true)
                Spacer(minLength: 0)
                HStack(alignment: .lastTextBaseline, spacing: 2) {
                    Text(noteLetter)
                        .font(.system(size: 64, weight: .semibold, design: .rounded))
                    Text(noteSuffix)
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .opacity(0.75)
                }
                .foregroundStyle(inTune ? Pedal.green : Pedal.ink)
                .shadow(color: inTune ? Pedal.green.opacity(0.55) : .clear, radius: 14)
                .frame(minWidth: 120)
                Spacer(minLength: 0)
                arrow(flat: false)
            }
            .frame(height: 76)
            TunerLED(tuner: t)
                .frame(height: 26)
            Text(stateText)
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(inTune ? Pedal.green : Pedal.dim)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Pedal.top, Pedal.bottom], startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(noteLetter)\(noteSuffix). \(stateText)")
    }

    /// ◀ lights when flat, ▶ when sharp (amber close, red far), both green when in tune.
    private func arrow(flat: Bool) -> some View {
        let on: Bool
        let color: Color
        if let c = cents {
            on = inTune || (abs(c) > 2 && (flat ? c < 0 : c > 0))
            color = inTune ? Pedal.green : (abs(c) > 15 ? Pedal.red : Pedal.amber)
        } else {
            on = false
            color = Pedal.off
        }
        return Image(systemName: flat ? "arrowtriangle.right.fill" : "arrowtriangle.left.fill")
            .font(.system(size: 18))
            .foregroundStyle(on ? color : Pedal.off)
            .shadow(color: on ? color.opacity(0.6) : .clear, radius: 6)
            .frame(width: 30)
    }

    private var noteLetter: String {
        guard let n = t.noteName else { return "–" }
        return String(n.prefix(1))
    }

    /// Accidental and octave: "♯2", "♭3".
    private var noteSuffix: String {
        guard let n = t.noteName else { return "" }
        let acc = n.dropFirst().replacingOccurrences(of: "#", with: "♯").replacingOccurrences(of: "b", with: "♭")
        return acc + (t.session.octave.map(String.init) ?? "")
    }

    private var modeLabel: String {
        if t.mode == .chromatic { return "CHROMATIC" }
        if let i = t.session.lockedString { return "STRING \(t.tuning.strings.count - i) · LOCKED" }
        return "AUTO · \(t.tuning.name.uppercased())"
    }

    private var stateText: String {
        guard let c = cents else { return t.isRunning ? "Play a string" : "Tuner paused" }
        let v = Int(c.rounded())
        if inTune { return "In tune" }
        if abs(c) <= 2 { return "Centered · hold it" }
        return v < 0 ? "\(v) cents · tune up" : "+\(v) cents · tune down"
    }

    // MARK: Pegs

    private var pegs: some View {
        HStack(spacing: 6) {
            PegButton(label: "Auto", wide: true, selected: t.mode == .preset && t.session.lockedString == nil,
                      lit: false, hue: Tokens.accentPrimary.color) {
                t.mode = .preset
                if let i = t.session.lockedString { t.toggleLock(string: i) }
            }
            ForEach(Array(t.tuning.strings.enumerated()), id: \.offset) { i, midi in
                PegButton(label: NoteMapper.name(noteIndex: ((midi % 12) + 12) % 12, naming: t.naming), wide: false,
                          selected: t.mode == .preset && t.session.lockedString == i,
                          lit: t.mode == .preset && t.session.detectedString == i && t.session.cents != nil,
                          hue: inTune ? Pedal.green : Tokens.accentPrimary.color) {
                    t.mode = .preset
                    t.toggleLock(string: i)
                }
                .help("String \(t.tuning.strings.count - i): lock the tuner to it")
            }
            PegButton(label: "", symbol: "pianokeys", wide: false, selected: t.mode == .chromatic, lit: false,
                      hue: Tokens.accentPrimary.color) { t.mode = .chromatic }
                .help("Chromatic: any note")
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(t.availableTunings, id: \.id) { tu in
                    Button(tu.name) { t.tuningID = tu.id }
                }
            } label: {
                Label(t.tuning.name, systemImage: "tuningfork").lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .font(.hub(TypeScale.small))
            if let tab = tabTuning, tab.strings != t.tuning.strings {
                Button {
                    useTabTuning(tab)
                } label: {
                    Text("Tab: \(tab.letters)")
                        .font(.hub(TypeScale.small, .medium))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Tokens.hueTabs.color.opacity(0.14), in: Capsule())
                        .foregroundStyle(Tokens.hueTabs.color)
                }
                .buttonStyle(.plain)
                .help("Tune to the open tab: \(tab.letters)")
            }
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                Button { t.a4 = max(415, t.a4 - 1) } label: { Image(systemName: "minus") }
                Text("A4 \(Int(t.a4))").monospacedDigit().frame(minWidth: 52)
                Button { t.a4 = min(466, t.a4 + 1) } label: { Image(systemName: "plus") }
            }
            .buttonStyle(.plain)
            .font(.hub(TypeScale.small))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Tokens.surfaceSubtle.color, in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Reference pitch, A4 = \(Int(t.a4)) hertz")
            .accessibilityAdjustableAction { d in
                t.a4 = d == .increment ? min(466, t.a4 + 1) : max(415, t.a4 - 1)
            }
        }
    }

    /// The open tab's tuning, when its selected track is a guitar or bass the tuner knows.
    private var tabTuning: (strings: [Int], letters: String, instrument: Instrument)? {
        guard let info = store.info, info.tracks.indices.contains(store.selectedTrack) else { return nil }
        let tr = info.tracks[store.selectedTrack]
        guard !tr.drums, !tr.tuningMidi.isEmpty else { return nil }
        let midi = tr.tuningMidi.map { Int($0) }
        let bass = (midi.first ?? 40) < 36
        let inst = Instrument.allCases.first { $0.stringCount == midi.count && ($0.rawValue.hasPrefix("bass") == bass) }
        guard let inst else { return nil }
        return (midi, tr.tuning.joined(), inst)
    }

    private func useTabTuning(_ tab: (strings: [Int], letters: String, instrument: Instrument)) {
        let tu = Tuning(id: "open-tab", name: "Tab (\(tab.letters))", instrument: tab.instrument, strings: tab.strings)
        try? t.saveCustomTuning(tu)
        if t.instrument != tab.instrument { t.instrument = tab.instrument }
        t.tuningID = tu.id
        t.mode = .preset
    }
}

/// Colours of the dark display, the same in every theme.
private enum Pedal {
    static let top = Color(red: 0.11, green: 0.12, blue: 0.14)
    static let bottom = Color(red: 0.05, green: 0.06, blue: 0.07)
    static let ink = Color(white: 0.94)
    static let dim = Color(white: 0.62)
    static let off = Color(white: 0.24)
    static let green = Color(red: 0.24, green: 0.89, blue: 0.48)
    static let amber = Color(red: 0.98, green: 0.72, blue: 0.24)
    static let red = Color(red: 1.0, green: 0.36, blue: 0.31)
}

/// A round string peg (or a capsule for "Auto"): filled when selected, a ring when the tuner hears it.
private struct PegButton: View {
    let label: String
    var symbol: String? = nil
    let wide: Bool
    let selected: Bool
    let lit: Bool
    let hue: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
                else { Text(label).font(.hub(wide ? TypeScale.small : 13, .semibold)) }
            }
            .frame(width: wide ? 50 : 32, height: 32)
            .foregroundStyle(selected ? Color.white : Tokens.inkPrimary.color)
            .background {
                Capsule().fill(selected ? hue : Tokens.surfaceSubtle.color)
            }
            .overlay {
                Capsule().strokeBorder(lit ? hue : Tokens.borderStrong.color, lineWidth: lit ? 2 : 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(symbol != nil ? "Chromatic" : label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: LED meter

struct TunerLED: NSViewRepresentable {
    let tuner: TunerEngine
    func makeNSView(context: Context) -> TunerLEDView { TunerLEDView(frame: .zero) }
    func updateNSView(_ v: TunerLEDView, context: Context) {
        v.tuner = tuner
        v.active = tuner.isRunning
        v.needsLayout = true
    }
}

/// 25 rounded segments from −50 to +50 cents. The segment under the reading lights at full
/// strength and its neighbours fade; the centre is green, the sides amber, the ends red.
final class TunerLEDView: LiveLayerView {
    weak var tuner: TunerEngine?
    private static let count = 25
    private var segments: [CALayer] = []
    private var shown: Double?

    override init(frame: NSRect) {
        super.init(frame: frame)
        for _ in 0..<Self.count {
            let l = CALayer()
            l.cornerCurve = .continuous
            layer?.addSublayer(l)
            segments.append(l)
        }
        frameUpdate()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func colorsChanged() { frameUpdate() }

    private static func hue(_ i: Int) -> NSColor {
        let d = abs(i - count / 2)
        if d == 0 { return NSColor(red: 0.24, green: 0.89, blue: 0.48, alpha: 1) }
        if d <= 5 { return NSColor(red: 0.98, green: 0.72, blue: 0.24, alpha: 1) }
        return NSColor(red: 1.0, green: 0.36, blue: 0.31, alpha: 1)
    }

    override func frameUpdate() {
        let n = Self.count
        let gap: CGFloat = 4
        let w = max(2, (bounds.width - gap * CGFloat(n - 1)) / CGFloat(n))
        // Ease the reading so the light glides instead of jumping between frames.
        let target = tuner?.session.cents
        if let c = target { shown = shown.map { $0 + (c - $0) * 0.35 } ?? c } else { shown = nil }
        let pos = shown.map { (max(-50, min(50, $0)) + 50) / 100 * Double(n - 1) }
        let inTune = tuner?.session.isInTune == true
        for (i, l) in segments.enumerated() {
            let centre = i == n / 2
            let h = centre ? bounds.height : bounds.height * 0.72
            l.frame = CGRect(x: CGFloat(i) * (w + gap), y: (bounds.height - h) / 2, width: w, height: h)
            l.cornerRadius = min(w, h) / 2
            var strength: CGFloat = 0
            if let p = pos {
                let d = abs(Double(i) - p)
                strength = CGFloat(max(0, 1 - d / 1.6))
            }
            if inTune && centre { strength = 1 }
            let base = NSColor(white: 0.24, alpha: 1)
            let on = Self.hue(i)
            l.backgroundColor = (strength > 0 ? base.blended(withFraction: strength, of: on) ?? on : base).cgColor
            l.shadowColor = on.cgColor
            l.shadowOpacity = Float(strength * 0.9)
            l.shadowRadius = 6
            l.shadowOffset = .zero
        }
    }

    override func shouldKeepRunning() -> Bool { tuner?.isRunning == true }
}
