import AudioCore
import StringHubDesign
import SwiftUI

// "Chords & scales": a reference for chords (with shapes for the current tuning), scales, the
// modes from brightest to darkest, and a piano. One root is shared by every tab; any chord or
// scale can be heard and shown on the piano. Everything is drawn once per change (no animation).

struct TheoryModule: View {
    enum Tab: String, CaseIterable, Identifiable {
        case chords = "Chords", scales = "Scales", modes = "Modes", piano = "Piano"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .chords: "guitar"
            case .scales: "music.note.list"
            case .modes: "circle.lefthalf.filled"
            case .piano: "pianokeys"
            }
        }
    }

    @AppStorage("theory.tab") private var tab: Tab = .chords
    @AppStorage("theory.root") private var root = 0
    @AppStorage("theory.chord") private var chordID = "maj7"
    @AppStorage("theory.scale") private var scaleID = "minpent"
    @AppStorage("theory.mode") private var modeID = "Dorian"
    @AppStorage("theory.labels") private var showIntervals = false
    @AppStorage("theory.tuning") private var tuningID = ""

    private var chord: ChordQuality { ChordQuality.all.first { $0.id == chordID } ?? ChordQuality.all[0] }
    private var scale: ScaleKind { ScaleKind.all.first { $0.id == scaleID } ?? ScaleKind.all[0] }
    private var mode: Mode { Mode.major.first { $0.id == modeID } ?? Mode.major[1] }
    private var tunings: [Tuning] { Tuning.factory.filter { $0.instrument == .guitar6 } }
    private var tuning: Tuning { tunings.first { $0.id == tuningID } ?? tunings.first ?? Tuning.defaultTuning(for: .guitar6) }
    private var rootName: String { Theory.roots[root].name }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                rootStrip
                switch tab {
                case .chords: chordsPage
                case .scales: scalesPage
                case .modes: modesPage
                case .piano: pianoPage
                }
            }
            .frame(maxWidth: 1180, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .background(Tokens.surfaceCanvas.color)
    }

    // MARK: Header and root

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            HubBadgeIcon("music.note.list", hue: Tokens.hueVideos, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("Chords & scales").font(.display(28))
                Text("A reference you can hear: shapes for your tuning, scales across the neck, modes and a piano.")
                    .font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
            }
            Spacer()
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { t in Text(t.rawValue).tag(t) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 320)
        }
    }

    private var rootStrip: some View {
        HStack(spacing: 6) {
            Text("Root").font(.hub(TypeScale.small, .semibold)).foregroundStyle(Tokens.inkMuted.color)
                .frame(width: 40, alignment: .leading)
            ForEach(Theory.roots.indices, id: \.self) { i in
                let on = i == root
                Button { root = i } label: {
                    Text(Theory.roots[i].name)
                        .font(.hub(14, on ? .semibold : .regular))
                        .frame(width: 40, height: 32)
                        .foregroundStyle(on ? Color.white : Tokens.inkPrimary.color)
                        .background(Capsule().fill(on ? Tokens.hueVideos.color : Tokens.surfaceSubtle.color))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer(minLength: 8)
            if tab != .piano {
                Toggle("Intervals", isOn: $showIntervals).toggleStyle(.switch).controlSize(.small)
                    .font(.hub(TypeScale.small))
                    .help("Label the dots with intervals (R, ♭3, 5…) instead of note names")
            }
        }
    }

    // MARK: Chords

    private var chordsPage: some View {
        let voicings = VoicingFinder.cached(root: Theory.roots[root].pc, quality: chord, tuning: tuning.strings)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                familyPicker(ChordQuality.Family.allCases.map(\.rawValue), selected: $chordID) { fam in
                    ChordQuality.all.filter { $0.family.rawValue == fam }.map { ($0.id, rootName + ($0.symbol.isEmpty ? "" : $0.symbol), $0.name) }
                }
                .frame(width: 300)
                VStack(alignment: .leading, spacing: 14) {
                    titleBlock(title: rootName + chord.symbol, subtitle: chord.name, formula: chord.formula,
                               notes: chord.formula.map { spellDegree($0) }) {
                        let midi = voicings.first.map { notes(of: $0) } ?? chord.formula.map { 48 + Theory.roots[root].pc + $0.semitones }
                        NotePlayer.shared.play(midi, voice: .steel, strum: 0.045)
                    }
                    MiniPiano(highlight: Set(chord.formula.map { (Theory.roots[root].pc + $0.semitones) % 12 }),
                              root: Theory.roots[root].pc)
                        .frame(height: 70)
                    tuningPicker
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hubCard(tint: Tokens.hueVideos)
            }
            if voicings.isEmpty {
                Text("No comfortable shape for this chord in this tuning within four frets.")
                    .font(.hub(TypeScale.body)).foregroundStyle(Tokens.inkMuted.color)
            } else {
                Text("Shapes · \(tuning.name)").font(.hub(TypeScale.small, .semibold)).foregroundStyle(Tokens.inkMuted.color)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 14)], spacing: 14) {
                    ForEach(voicings, id: \.self) { v in
                        Button { NotePlayer.shared.play(notes(of: v), voice: .steel, strum: 0.045) } label: {
                            ChordDiagram(voicing: v, tuning: tuning.strings, root: Theory.roots[root].pc,
                                         labels: labels(for: chord.formula), showIntervals: showIntervals)
                                .frame(height: 200)
                                .padding(12)
                                .hubCard()
                        }
                        .buttonStyle(.plain)
                        .help("Play this shape")
                        .accessibilityLabel(describe(v))
                    }
                }
            }
        }
    }

    private var tuningPicker: some View {
        Picker("Tuning", selection: Binding(get: { tuning.id }, set: { tuningID = $0 })) {
            ForEach(tunings, id: \.id) { Text($0.name).tag($0.id) }
        }
        .font(.hub(TypeScale.small))
        .frame(maxWidth: 280)
    }

    private func notes(of v: Voicing) -> [Int] {
        v.frets.enumerated().compactMap { i, f in f.map { tuning.strings[i] + $0 } }
    }

    private func describe(_ v: Voicing) -> String {
        "Shape at fret \(v.base): " + v.frets.map { $0.map(String.init) ?? "x" }.joined(separator: " ")
    }

    // MARK: Scales

    private var scalesPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                familyPicker(ScaleKind.Family.allCases.map(\.rawValue), selected: $scaleID) { fam in
                    ScaleKind.all.filter { $0.family.rawValue == fam }.map { ($0.id, $0.name, "") }
                }
                .frame(width: 300)
                VStack(alignment: .leading, spacing: 14) {
                    titleBlock(title: "\(rootName) \(scale.name.lowercased())", subtitle: scale.blurb, formula: scale.formula,
                               notes: scale.formula.map { spellDegree($0) }) {
                        playScale(scale.formula)
                    }
                    MiniPiano(highlight: Set(scale.formula.map { (Theory.roots[root].pc + $0.semitones) % 12 }), root: Theory.roots[root].pc)
                        .frame(height: 70)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hubCard(tint: Tokens.hueVideos)
            }
            neck(formula: scale.formula, character: nil)
        }
    }

    private func playScale(_ formula: [Degree]) {
        let base = 52 + ((Theory.roots[root].pc - 4) % 12 + 12) % 12 // from the low E octave up
        var notes = formula.map { base + $0.semitones }
        notes.append(base + 12)
        NotePlayer.shared.play(notes, voice: .nylon, strum: 0.22, length: 0.5)
    }

    private func neck(formula: [Degree], character: Int?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("On the neck · \(tuning.name)").font(.hub(TypeScale.small, .semibold)).foregroundStyle(Tokens.inkMuted.color)
                Spacer()
                tuningPicker
            }
            NeckMap(tuning: tuning.strings, root: Theory.roots[root].pc, formula: formula,
                    names: Dictionary(uniqueKeysWithValues: formula.map { ((Theory.roots[root].pc + $0.semitones) % 12, spellDegree($0)) }),
                    showIntervals: showIntervals, character: character)
                .frame(height: 250)
            RoleLegend()
        }
        .padding(18)
        .hubCard()
    }

    // MARK: Modes

    private var modesPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                ForEach(Mode.major) { m in
                    let on = m.id == modeID
                    Button { modeID = m.id } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            BrightnessBar(value: m.brightness, on: on)
                            Text(m.name).font(.hub(15, .semibold))
                            Text(m.chord).font(.hub(TypeScale.small)).foregroundStyle(on ? Color.white.opacity(0.85) : Tokens.inkMuted.color)
                        }
                        .foregroundStyle(on ? Color.white : Tokens.inkPrimary.color)
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(on ? Tokens.hueVideos.color : Tokens.surfaceFloating.color))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(on ? Color.clear : Tokens.borderHairline.color))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    titleBlock(title: "\(rootName) \(mode.name)", subtitle: mode.mood, formula: mode.formula,
                               notes: mode.formula.map { spellDegree($0) }, character: mode.character) {
                        playScale(mode.formula)
                    }
                    Text(parentLine).font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hubCard(tint: Tokens.hueVideos)
                MiniPiano(highlight: Set(mode.formula.map { (Theory.roots[root].pc + $0.semitones) % 12 }), root: Theory.roots[root].pc,
                          accent: (Theory.roots[root].pc + mode.character) % 12)
                    .frame(width: 360, height: 90)
                    .padding(18)
                    .hubCard()
            }
            neck(formula: mode.formula, character: (Theory.roots[root].pc + mode.character) % 12)
        }
    }

    /// "Same notes as B♭ major": the parent major of the selected mode.
    private var parentLine: String {
        let order = ["Ionian", "Dorian", "Phrygian", "Lydian", "Mixolydian", "Aeolian", "Locrian"]
        let offsets = [0, 2, 4, 5, 7, 9, 11]
        guard let i = order.firstIndex(of: mode.name) else { return "" }
        let parent = ((Theory.roots[root].pc - offsets[i]) % 12 + 12) % 12
        let name = Theory.roots.first { $0.pc == parent }?.name ?? Theory.name(parent)
        let character = mode.formula.first { $0.semitones % 12 == mode.character }?.label ?? ""
        return "Same notes as \(name) major. Its colour note is the \(character)."
    }

    // MARK: Piano

    @State private var pianoShows = "chord"

    private var pianoPage: some View {
        let pc = Theory.roots[root].pc
        let formula: [Degree] = pianoShows == "chord" ? chord.formula : pianoShows == "scale" ? scale.formula : mode.formula
        let title = pianoShows == "chord" ? rootName + chord.symbol : pianoShows == "scale" ? "\(rootName) \(scale.name.lowercased())" : "\(rootName) \(mode.name)"
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Picker("Show", selection: $pianoShows) {
                    Text("Chord: \(rootName + chord.symbol)").tag("chord")
                    Text("Scale: \(scale.name)").tag("scale")
                    Text("Mode: \(mode.name)").tag("mode")
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 520)
                Spacer()
                Button {
                    if pianoShows == "chord" {
                        NotePlayer.shared.play(formula.map { 60 + pc + $0.semitones }, voice: .piano, strum: 0.03, length: 2)
                    } else {
                        var n = formula.map { 60 + pc + $0.semitones }
                        n.append(72 + pc)
                        NotePlayer.shared.play(n, voice: .piano, strum: 0.22, length: 0.6)
                    }
                } label: { Label("Play \(title)", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
                    .tint(Tokens.hueVideos.color)
            }
            PianoKeyboard(lowest: 48, octaves: 3, highlight: Set(formula.map { (pc + $0.semitones) % 12 }), root: pc,
                          names: Dictionary(uniqueKeysWithValues: formula.map { ((pc + $0.semitones) % 12, spellDegree($0)) }))
                .frame(height: 220)
                .padding(18)
                .hubCard()
            Text("Click any key to hear it. Highlighted keys belong to \(title); the root is filled.")
                .font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
        }
    }

    // MARK: Shared pieces

    private func spellDegree(_ d: Degree) -> String {
        let letter = Theory.letterIndex(of: rootName) + (d.degree - 1) % 7
        return Theory.spell(Theory.roots[root].pc + d.semitones, letter: letter)
    }

    private func labels(for formula: [Degree]) -> [Int: (note: String, interval: String, role: Degree.Role)] {
        var out: [Int: (String, String, Degree.Role)] = [:]
        for d in formula { out[(Theory.roots[root].pc + d.semitones) % 12] = (spellDegree(d), d.label, d.role) }
        return out
    }

    private func titleBlock(title: String, subtitle: String, formula: [Degree], notes: [String], character: Int? = nil,
                            play: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.display(34))
                Spacer()
                Button(action: play) {
                    Label("Play", systemImage: "play.fill")
                        .font(.hub(TypeScale.small, .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(Tokens.hueVideos.color))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            Text(subtitle).font(.hub(TypeScale.body)).foregroundStyle(Tokens.inkMuted.color)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ForEach(Array(formula.enumerated()), id: \.offset) { i, d in
                    let isChar = character.map { d.semitones % 12 == $0 } ?? false
                    VStack(spacing: 3) {
                        Text(d.label).font(.hub(12, .semibold))
                            .frame(minWidth: 34, minHeight: 26)
                            .foregroundStyle(.white)
                            .background(Capsule().fill(RoleColor.of(d.role)))
                            .overlay(Capsule().strokeBorder(isChar ? Tokens.inkPrimary.color : .clear, lineWidth: 2))
                        Text(notes[i]).font(.hub(13)).foregroundStyle(Tokens.inkPrimary.color)
                    }
                }
            }
        }
    }

    private func familyPicker(_ families: [String], selected: Binding<String>,
                              items: @escaping (String) -> [(id: String, title: String, detail: String)]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(families, id: \.self) { fam in
                VStack(alignment: .leading, spacing: 6) {
                    Text(fam.uppercased()).font(.ui(10, .semibold)).tracking(0.9).foregroundStyle(Tokens.inkMuted.color)
                    FlowLayout(spacing: 6) {
                        ForEach(items(fam), id: \.id) { it in
                            let on = it.id == selected.wrappedValue
                            Button { selected.wrappedValue = it.id } label: {
                                Text(it.title)
                                    .font(.hub(13, on ? .semibold : .regular))
                                    .padding(.horizontal, 11).padding(.vertical, 6)
                                    .foregroundStyle(on ? Color.white : Tokens.inkPrimary.color)
                                    .background(Capsule().fill(on ? Tokens.hueVideos.color : Tokens.surfaceSubtle.color))
                            }
                            .buttonStyle(.plain)
                            .help(it.detail)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .padding(16)
        .hubCard()
    }
}

// MARK: - Colours

enum RoleColor {
    static func of(_ r: Degree.Role) -> Color {
        switch r {
        case .root: Tokens.hueVideos.color
        case .third: Tokens.hueToday.color
        case .fifth: Tokens.hueMethods.color
        case .seventh: Tokens.hueStats.color
        case .colour: Tokens.hueTabs.color
        }
    }
}

private struct RoleLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            ForEach([("Root", Degree.Role.root), ("3rd", .third), ("5th", .fifth), ("7th", .seventh), ("Other", .colour)], id: \.0) { name, r in
                HStack(spacing: 5) {
                    Circle().fill(RoleColor.of(r)).frame(width: 9, height: 9)
                    Text(name).font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct BrightnessBar: View {
    let value: Int
    let on: Bool
    var body: some View {
        HStack(spacing: 2) {
            ForEach(-3...3, id: \.self) { i in
                Capsule()
                    .fill(i <= value ? (on ? Color.white : Tokens.hueTabs.color) : (on ? Color.white.opacity(0.25) : Tokens.surfaceSubtle.color))
                    .frame(width: 9, height: 4)
            }
        }
        .accessibilityLabel("Brightness \(value)")
    }
}

/// Wraps chips onto as many lines as they need.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > width, x > 0 { x = 0; y += row + spacing; row = 0 }
            x += sz.width + spacing
            row = max(row, sz.height)
        }
        return CGSize(width: width, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            row = max(row, sz.height)
        }
    }
}

// MARK: - Chord diagram

/// A vertical chord box: nut or fret number, five frets, ○ and × above, coloured dots (with a
/// barre when one finger lies across), and the strings' notes under it.
struct ChordDiagram: View {
    let voicing: Voicing
    let tuning: [Int]
    let root: Int
    let labels: [Int: (note: String, interval: String, role: Degree.Role)]
    let showIntervals: Bool

    var body: some View {
        Canvas { ctx, size in
            let n = tuning.count
            let frets = 5
            let top: CGFloat = 26, bottom: CGFloat = 24
            let left: CGFloat = 26, right: CGFloat = 14
            let w = size.width - left - right
            let h = size.height - top - bottom
            let sx = w / CGFloat(n - 1)
            let fy = h / CGFloat(frets)
            let base = voicing.frets.compactMap { $0 }.max() ?? 0 <= 4 ? 1 : voicing.base
            let ink = Tokens.inkPrimary.color
            let line = Tokens.inkMuted.color.opacity(0.55)
            // Nut or position.
            if base == 1 {
                ctx.fill(Path(roundedRect: CGRect(x: left - 1, y: top - 5, width: w + 2, height: 5), cornerRadius: 2), with: .color(ink))
            } else {
                ctx.draw(Text("\(base)fr").font(.hub(11, .semibold)).foregroundStyle(Tokens.inkMuted.color),
                         at: CGPoint(x: left - 13, y: top + fy / 2))
            }
            for f in 0...frets {
                var p = Path(); p.move(to: CGPoint(x: left, y: top + CGFloat(f) * fy)); p.addLine(to: CGPoint(x: left + w, y: top + CGFloat(f) * fy))
                ctx.stroke(p, with: .color(line), lineWidth: 1)
            }
            for s in 0..<n {
                var p = Path(); p.move(to: CGPoint(x: left + CGFloat(s) * sx, y: top)); p.addLine(to: CGPoint(x: left + CGFloat(s) * sx, y: top + h))
                ctx.stroke(p, with: .color(line), lineWidth: 1 + CGFloat(n - 1 - s) * 0.18)
            }
            let r = min(sx * 0.46, fy * 0.4)
            if let b = voicing.barre, b.to > b.from {
                let y = top + (CGFloat(b.fret - base) + 0.5) * fy
                let rect = CGRect(x: left + CGFloat(b.from) * sx - r, y: y - r, width: CGFloat(b.to - b.from) * sx + 2 * r, height: 2 * r)
                ctx.fill(Path(roundedRect: rect, cornerRadius: r), with: .color(Tokens.inkMuted.color.opacity(0.28)))
            }
            for (s, f) in voicing.frets.enumerated() {
                let x = left + CGFloat(s) * sx
                guard let f else {
                    ctx.draw(Text("×").font(.hub(13, .semibold)).foregroundStyle(Tokens.inkMuted.color), at: CGPoint(x: x, y: top - 14))
                    continue
                }
                let pc = (tuning[s] + f) % 12
                let lab = labels[pc]
                let colour = RoleColor.of(lab?.role ?? .colour)
                if f == 0 {
                    ctx.stroke(Path(ellipseIn: CGRect(x: x - 5, y: top - 19, width: 10, height: 10)), with: .color(colour), lineWidth: 2)
                } else {
                    let y = top + (CGFloat(f - base) + 0.5) * fy
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(colour))
                    if let lab {
                        let t = showIntervals ? lab.interval : lab.note
                        ctx.draw(Text(t).font(.hub(r > 9 ? 11 : 9, .bold)).foregroundStyle(.white), at: CGPoint(x: x, y: y))
                    }
                }
                if let lab {
                    ctx.draw(Text(showIntervals ? lab.interval : lab.note).font(.hub(10)).foregroundStyle(Tokens.inkMuted.color),
                             at: CGPoint(x: x, y: size.height - 9))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Neck map

/// The whole neck to the 15th fret, every note of the scale or mode as a dot coloured by its role.
/// The root is larger; the mode's colour note gets a ring.
struct NeckMap: View {
    let tuning: [Int]
    let root: Int
    let formula: [Degree]
    let names: [Int: String]
    let showIntervals: Bool
    let character: Int?

    var body: some View {
        Canvas { ctx, size in
            let frets = 15
            let n = tuning.count
            let left: CGFloat = 34, right: CGFloat = 10, top: CGFloat = 14, bottom: CGFloat = 36
            let w = size.width - left - right, h = size.height - top - bottom
            let fx = w / CGFloat(frets + 1) // column 0 is the open string
            let sy = h / CGFloat(n - 1)
            let board = CGRect(x: left + fx, y: top - 6, width: w - fx, height: h + 12)
            ctx.fill(Path(roundedRect: board, cornerRadius: 6), with: .color(Tokens.surfaceSubtle.color))
            // Inlays.
            for f in [3, 5, 7, 9, 15] {
                let x = left + (CGFloat(f) + 0.5) * fx
                ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: top + h / 2 - 4, width: 8, height: 8)), with: .color(Tokens.inkMuted.color.opacity(0.18)))
            }
            for y in [top + h * 0.25, top + h * 0.75] {
                let x = left + 12.5 * fx
                ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)), with: .color(Tokens.inkMuted.color.opacity(0.18)))
            }
            // Frets and nut.
            for f in 1...(frets + 1) {
                let x = left + CGFloat(f) * fx
                var p = Path(); p.move(to: CGPoint(x: x, y: top - 6)); p.addLine(to: CGPoint(x: x, y: top + h + 6))
                ctx.stroke(p, with: .color(f == 1 ? Tokens.inkPrimary.color : Tokens.inkMuted.color.opacity(0.4)), lineWidth: f == 1 ? 4 : 1.2)
                if f <= frets, [1, 3, 5, 7, 9, 12, 15].contains(f) {
                    ctx.draw(Text("\(f)").font(.hub(10)).foregroundStyle(Tokens.inkMuted.color),
                             at: CGPoint(x: left + (CGFloat(f) + 0.5) * fx, y: size.height - 10))
                }
            }
            // Strings, highest on top as a guitarist looks down at it.
            for s in 0..<n {
                let y = top + CGFloat(n - 1 - s) * sy
                var p = Path(); p.move(to: CGPoint(x: left + fx * 0.6, y: y)); p.addLine(to: CGPoint(x: left + w, y: y))
                ctx.stroke(p, with: .color(Tokens.inkMuted.color.opacity(0.7)), lineWidth: 0.8 + CGFloat(n - 1 - (n - 1 - s)) * 0.0 + CGFloat(s == 0 ? 1.2 : s == 1 ? 0.9 : s == 2 ? 0.6 : 0.3))
                ctx.draw(Text(Theory.name(tuning[s] % 12)).font(.hub(11, .semibold)).foregroundStyle(Tokens.inkMuted.color),
                         at: CGPoint(x: 12, y: y))
            }
            let roles = Dictionary(formula.map { (($0.semitones + root) % 12, $0) }, uniquingKeysWith: { a, _ in a })
            let r = min(fx, sy) * 0.4
            for s in 0..<n {
                let y = top + CGFloat(n - 1 - s) * sy
                for f in 0...frets {
                    let pc = (tuning[s] + f) % 12
                    guard let d = roles[pc] else { continue }
                    let x = f == 0 ? left + fx * 0.45 : left + (CGFloat(f) + 0.5) * fx
                    let rr = d.role == .root ? r * 1.12 : r * 0.92
                    let rect = CGRect(x: x - rr, y: y - rr, width: 2 * rr, height: 2 * rr)
                    ctx.fill(Path(ellipseIn: rect), with: .color(RoleColor.of(d.role)))
                    if pc == character {
                        ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -3.5, dy: -3.5)), with: .color(Tokens.inkPrimary.color), lineWidth: 2)
                    }
                    let t = showIntervals ? d.label : (names[pc] ?? "")
                    ctx.draw(Text(t).font(.hub(rr > 9 ? 10 : 8, .semibold)).foregroundStyle(.white), at: CGPoint(x: x, y: y))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Fretboard with \(formula.count) notes marked from the open strings to fret 15")
    }
}

// MARK: - Piano

/// A playable keyboard: highlighted keys are tinted by role, the root filled; click to hear a key.
struct PianoKeyboard: View {
    let lowest: Int
    let octaves: Int
    let highlight: Set<Int>
    let root: Int
    let names: [Int: String]

    private static let whitePCs = [0, 2, 4, 5, 7, 9, 11]
    private static let blackAfter: [Int: Int] = [0: 1, 2: 3, 5: 6, 7: 8, 9: 10] // white pc → black pc

    var body: some View {
        GeometryReader { geo in
            let whites = octaves * 7 + 1
            let ww = geo.size.width / CGFloat(whites)
            let bh = geo.size.height * 0.62
            ZStack(alignment: .topLeading) {
                ForEach(0..<whites, id: \.self) { i in
                    let midi = lowest + (i / 7) * 12 + Self.whitePCs[i % 7]
                    key(midi: midi, black: false)
                        .frame(width: ww - 2, height: geo.size.height)
                        .offset(x: CGFloat(i) * ww + 1)
                }
                ForEach(0..<(whites - 1), id: \.self) { i in
                    if let b = Self.blackAfter[Self.whitePCs[i % 7]] {
                        let midi = lowest + (i / 7) * 12 + b
                        key(midi: midi, black: true)
                            .frame(width: ww * 0.62, height: bh)
                            .offset(x: CGFloat(i + 1) * ww - ww * 0.31)
                    }
                }
            }
        }
    }

    private func key(midi: Int, black: Bool) -> some View {
        let pc = midi % 12
        let on = highlight.contains(pc)
        let isRoot = pc == root
        let tint = isRoot ? Tokens.hueVideos.color : Tokens.hueToday.color
        return Button { NotePlayer.shared.play([midi], voice: .piano, length: 1.4) } label: {
            ZStack(alignment: .bottom) {
                UnevenRoundedRectangle(bottomLeadingRadius: black ? 5 : 8, bottomTrailingRadius: black ? 5 : 8)
                    .fill(black
                          ? AnyShapeStyle(LinearGradient(colors: [Color(white: 0.22), Color(white: 0.06)], startPoint: .top, endPoint: .bottom))
                          : AnyShapeStyle(LinearGradient(colors: [Color.white, Color(white: 0.93)], startPoint: .top, endPoint: .bottom)))
                    .overlay(UnevenRoundedRectangle(bottomLeadingRadius: black ? 5 : 8, bottomTrailingRadius: black ? 5 : 8)
                        .strokeBorder(Color.black.opacity(black ? 0.6 : 0.18), lineWidth: 1))
                    .shadow(color: .black.opacity(black ? 0.35 : 0.08), radius: black ? 2 : 1, y: 1)
                if on {
                    VStack(spacing: 3) {
                        Circle().fill(isRoot ? tint : tint.opacity(0.85))
                            .frame(width: black ? 16 : 22, height: black ? 16 : 22)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: isRoot ? 2 : 0))
                        if let n = names[pc] {
                            Text(n).font(.hub(black ? 9 : 11, .semibold))
                                .foregroundStyle(black ? Color.white : Color.black.opacity(0.75))
                        }
                    }
                    .padding(.bottom, black ? 8 : 12)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(Theory.name(pc)) \(midi / 12 - 1)\(on ? (isRoot ? ", root" : ", in the selection") : "")")
    }
}

/// A one-octave strip that shows which keys a chord or scale uses (not playable).
struct MiniPiano: View {
    let highlight: Set<Int>
    let root: Int
    var accent: Int? = nil

    var body: some View {
        Canvas { ctx, size in
            let whites = [0, 2, 4, 5, 7, 9, 11]
            let ww = size.width / 14
            for i in 0..<14 {
                let pc = whites[i % 7]
                let rect = CGRect(x: CGFloat(i) * ww + 0.5, y: 0, width: ww - 1, height: size.height)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(fill(pc, white: true)))
                ctx.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(.black.opacity(0.15)), lineWidth: 1)
                if pc == accent { ctx.stroke(Path(roundedRect: rect.insetBy(dx: 2, dy: 2), cornerRadius: 3), with: .color(Tokens.inkPrimary.color), lineWidth: 2) }
            }
            for i in 0..<13 {
                let w = whites[i % 7]
                guard [0, 2, 5, 7, 9].contains(w) else { continue }
                let pc = w + 1
                let rect = CGRect(x: CGFloat(i + 1) * ww - ww * 0.3, y: 0, width: ww * 0.6, height: size.height * 0.6)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(fill(pc, white: false)))
                if pc == accent { ctx.stroke(Path(roundedRect: rect.insetBy(dx: -2, dy: -2), cornerRadius: 3), with: .color(Tokens.inkPrimary.color), lineWidth: 2) }
            }
        }
        .accessibilityHidden(true)
    }

    private func fill(_ pc: Int, white: Bool) -> Color {
        if pc == root { return Tokens.hueVideos.color }
        if highlight.contains(pc) { return Tokens.hueToday.color.opacity(white ? 0.55 : 0.9) }
        return white ? Color.white : Color(white: 0.12)
    }
}
