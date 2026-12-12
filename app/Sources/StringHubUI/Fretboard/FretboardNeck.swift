import AudioCore
import StringHubDesign
import SwiftUI

/// Something drawn on a fret: a note, the root of an interval, a hint, a miss, a mastery dot…
struct NeckMark: Identifiable {
    enum Style: Equatable {
        case note          // Pitch-coloured pill with the note name.
        case root          // A note with a bright ring: the reference for an interval.
        case question      // The position asked about in "Name the note".
        case hint          // A glowing ring around a right answer.
        case wrong         // Where a wrong answer landed.
        case found         // A right answer that stays on the neck.
        case heat(Int?)    // Mastery box, nil when never practised.
        case outcome(BoardAttempt.Outcome)
    }
    let row: Int
    let fret: Int
    var label = ""
    var style: Style = .note
    var id: String { "\(row)-\(fret)-\(label)-\(String(describing: style))" }
}

/// A drawn neck: rosewood board, fret wires spaced like a real scale, inlays, strings that thicken
/// towards the bass, the nut and open strings. Everything is drawn once per change; marks sit on top.
struct FretNeck: View {
    let tuning: Tuning
    var zone: BoardZone?
    var lastFret = 12
    var lefty = false
    var marks: [NeckMark] = []
    var highlightRow: Int?
    var naming: NoteNaming = .anglo
    var pick: ((BoardPosition) -> Void)?
    var rowHeight: CGFloat = 38

    @State private var hover: Int?

    private let labelWidth: CGFloat = 46
    private let openWidth: CGFloat = 46
    private let top: CGFloat = 10
    private let numbers: CGFloat = 26

    var body: some View {
        GeometryReader { g in
            let geo = NeckGeometry(width: g.size.width, strings: tuning.strings.count, lastFret: lastFret, lefty: lefty,
                                   labelWidth: labelWidth, openWidth: openWidth, top: top, rowHeight: rowHeight)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in draw(ctx, size, geo) }
                ForEach(marks) { m in
                    mark(m, geo)
                        .position(x: geo.center(m.fret), y: geo.y(m.row))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                if let pick { hitTargets(geo, pick) }
            }
        }
        .frame(height: top + CGFloat(tuning.strings.count) * rowHeight + numbers)
        .accessibilityElement(children: pick == nil ? .ignore : .contain)
        .accessibilityLabel(pick == nil ? "Fretboard" : "Fretboard, choose a position")
    }

    // MARK: Drawing

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ geo: NeckGeometry) {
        let n = tuning.strings.count
        let boardTop = top, boardBottom = top + CGFloat(n) * rowHeight
        let nut = geo.wire(0), end = geo.wire(lastFret)
        let board = CGRect(x: min(nut, end), y: boardTop, width: abs(end - nut), height: boardBottom - boardTop)

        // Open-string lane and string labels.
        let lane = CGRect(x: lefty ? nut : 0, y: boardTop, width: labelWidth + openWidth, height: board.height)
        ctx.fill(Path(roundedRect: lane, cornerRadius: 10), with: .color(Tokens.surfaceSubtle.color))

        // Rosewood with a little grain.
        ctx.fill(Path(roundedRect: board, cornerRadius: 6),
                 with: .linearGradient(Gradient(colors: [FretboardStyle.timber.color, FretboardStyle.timberDeep.color]),
                                       startPoint: CGPoint(x: board.midX, y: board.minY), endPoint: CGPoint(x: board.midX, y: board.maxY)))
        var grain = Path()
        for i in 0..<9 {
            let y = board.minY + board.height * (CGFloat(i) + 0.5) / 9
            grain.move(to: CGPoint(x: board.minX, y: y))
            grain.addCurve(to: CGPoint(x: board.maxX, y: y + CGFloat(i % 3 - 1) * 3),
                           control1: CGPoint(x: board.minX + board.width * 0.33, y: y - 4),
                           control2: CGPoint(x: board.minX + board.width * 0.66, y: y + 4))
        }
        ctx.stroke(grain, with: .color(.black.opacity(0.10)), lineWidth: 1)

        // Inlays.
        for f in [3, 5, 7, 9, 15, 17, 19, 21] where f <= lastFret {
            let c = CGPoint(x: geo.center(f), y: board.midY)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(FretboardStyle.pearl.color.opacity(0.85)))
        }
        for f in [12, 24] where f <= lastFret {
            for dy in [-1.0, 1.0] {
                let c = CGPoint(x: geo.center(f), y: board.midY + dy * board.height * 0.25)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(FretboardStyle.pearl.color.opacity(0.85)))
            }
        }

        // Outside the zone, the board is shaded so the playing area stands out.
        if let zone {
            for row in 0..<n {
                for f in 0...lastFret where !(zone.rows.contains(row) && (zone.lo...max(zone.lo, zone.hi)).contains(f)) {
                    let x0 = f == 0 ? (lefty ? nut : labelWidth) : geo.wire(f - 1), x1 = f == 0 ? (lefty ? nut + openWidth : nut) : geo.wire(f)
                    let rect = CGRect(x: min(x0, x1), y: geo.y(row) - rowHeight / 2, width: abs(x1 - x0), height: rowHeight)
                    ctx.fill(Path(rect), with: .color(.black.opacity(f == 0 ? 0.08 : 0.38)))
                }
            }
        }

        // Fret wires, then the nut.
        for f in 1...max(1, lastFret) {
            let x = geo.wire(f)
            ctx.fill(Path(CGRect(x: x - 1.5, y: boardTop, width: 3, height: board.height)), with: .color(FretboardStyle.metal.color))
            ctx.fill(Path(CGRect(x: x - 0.5, y: boardTop, width: 1, height: board.height)), with: .color(.white.opacity(0.35)))
        }
        ctx.fill(Path(roundedRect: CGRect(x: nut - 3.5, y: boardTop - 2, width: 7, height: board.height + 4), cornerRadius: 2),
                 with: .color(FretboardStyle.ivory.color))

        // Strings: wound ones are bronze and thicker.
        for row in 0..<n {
            let y = geo.y(row)
            let weight = n > 1 ? CGFloat(n - 1 - row) / CGFloat(n - 1) : 0
            let thick = 1.1 + 2.6 * weight
            let wound = tuning.strings[row] < 55 // Below G3 strings are usually wound.
            let x0 = lefty ? end : labelWidth + 6, x1 = lefty ? size.width - labelWidth - 6 : end
            var line = Path()
            line.move(to: CGPoint(x: x0, y: y)); line.addLine(to: CGPoint(x: x1, y: y))
            ctx.stroke(line, with: .color(.black.opacity(0.35)), lineWidth: thick + 1.2)
            ctx.stroke(line, with: .color(wound ? FretboardStyle.wound.color : FretboardStyle.plain.color), lineWidth: thick)

            // Open note name in the label lane.
            let open = tuning.strings[row]
            let lx = lefty ? size.width - labelWidth / 2 : labelWidth / 2
            let isHot = row == highlightRow
            if isHot {
                ctx.fill(Path(roundedRect: CGRect(x: lx - 19, y: y - 12, width: 38, height: 24), cornerRadius: 12),
                         with: .color(Tokens.accentSignal.color))
            }
            ctx.draw(Text("\(n - row)").font(.hub(10, .semibold)).foregroundStyle(isHot ? Color.white.opacity(0.8) : Tokens.inkMuted.color),
                     at: CGPoint(x: lx - 11, y: y))
            ctx.draw(Text(NoteMapper.name(noteIndex: open % 12, naming: naming)).font(.display(14))
                        .foregroundStyle(isHot ? Color.white : Tokens.inkPrimary.color),
                     at: CGPoint(x: lx + 6, y: y))
        }

        // Fret numbers.
        for f in 0...lastFret {
            let strong = [3, 5, 7, 9, 12, 15, 17, 19, 21, 24].contains(f)
            ctx.draw(Text(f == 0 ? "0" : "\(f)").font(.hub(12, strong ? .bold : .regular))
                        .foregroundStyle(strong ? Tokens.inkPrimary.color : Tokens.inkMuted.color),
                     at: CGPoint(x: geo.center(f), y: boardBottom + numbers / 2 + 2))
        }
    }

    // MARK: Marks

    @ViewBuilder
    private func mark(_ m: NeckMark, _ geo: NeckGeometry) -> some View {
        let midi = tuning.strings[m.row] + m.fret
        let pitch = FretboardStyle.pitches[midi % 12].color
        switch m.style {
        case .note, .found, .root:
            Text(m.label).font(.display(14)).foregroundStyle(FretboardStyle.noteInk.color)
                .frame(minWidth: 32, minHeight: 26).padding(.horizontal, 2)
                .background(pitch, in: Capsule())
                .overlay {
                    if m.style == .root { Capsule().strokeBorder(.white, lineWidth: 3) }
                    if m.style == .found { Capsule().strokeBorder(Tokens.statusOK.color, lineWidth: 2.5) }
                }
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        case .question:
            ZStack {
                Circle().fill(Tokens.accentSignal.color.opacity(0.35)).frame(width: 42, height: 42)
                Circle().fill(Tokens.accentSignal.color).frame(width: 30, height: 30)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                Text("?").font(.display(16, .bold)).foregroundStyle(.white)
            }
        case .hint:
            ZStack {
                Circle().strokeBorder(Tokens.statusWarn.color, lineWidth: 3).frame(width: 36, height: 36)
                Circle().fill(Tokens.statusWarn.color.opacity(0.25)).frame(width: 30, height: 30)
                if !m.label.isEmpty { Text(m.label).font(.display(12)).foregroundStyle(.white) }
            }
        case .wrong:
            Image(systemName: "xmark").font(.system(size: 13, weight: .black)).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(Tokens.statusDanger.color, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1.5))
        case .heat(let box):
            Text(m.label).font(.hub(11, .semibold))
                .foregroundStyle(box == nil ? FretboardStyle.ivory.color.opacity(0.75) : FretboardStyle.noteInk.color)
                .frame(width: 28, height: 22)
                .background(box.map { FretboardStyle.heat[$0].color } ?? Color.white.opacity(0.12), in: Capsule())
        case .outcome(let o):
            let color = o == .correct ? Tokens.statusOK.color : o == .assisted ? Tokens.statusWarn.color : Tokens.statusDanger.color
            Text(m.label).font(.display(13)).foregroundStyle(FretboardStyle.noteInk.color)
                .frame(minWidth: 30, minHeight: 24).padding(.horizontal, 2)
                .background(color, in: Capsule())
        }
    }

    // MARK: Picking

    private func hitTargets(_ geo: NeckGeometry, _ pick: @escaping (BoardPosition) -> Void) -> some View {
        let rows = (0..<tuning.strings.count).filter { zone?.rows.contains($0) ?? true }
        let frets = zone.map { Array($0.lo...max($0.lo, $0.hi)) } ?? Array(0...lastFret)
        return ForEach(rows, id: \.self) { row in
            ForEach(frets, id: \.self) { f in
                let p = BoardPosition(row: row, fret: f, midi: tuning.strings[row] + f)
                let w = max(18, geo.cellWidth(f))
                Button { pick(p) } label: {
                    ZStack {
                        Rectangle().fill(Color.white.opacity(0.001))
                        if hover == p.key {
                            Circle().strokeBorder(FretboardStyle.ivory.color.opacity(0.85), lineWidth: 2).frame(width: 28, height: 28)
                        }
                    }
                    .frame(width: w, height: rowHeight)
                }
                .buttonStyle(.plain)
                .onHover { inside in hover = inside ? p.key : (hover == p.key ? nil : hover) }
                .position(x: geo.center(f), y: geo.y(row))
                .accessibilityLabel("String \(tuning.strings.count - row), fret \(f)")
            }
        }
    }
}

/// Where frets and strings land for a given width. Fret wires follow the equal-tempered scale.
struct NeckGeometry {
    let width: CGFloat
    let strings: Int
    let lastFret: Int
    let lefty: Bool
    let labelWidth: CGFloat
    let openWidth: CGFloat
    let top: CGFloat
    let rowHeight: CGFloat

    private var nutX: CGFloat { labelWidth + openWidth }
    private var scale: CGFloat {
        (width - nutX - 10) / CGFloat(1 - pow(2, -Double(lastFret) / 12))
    }

    private func flip(_ x: CGFloat) -> CGFloat { lefty ? width - x : x }

    func wire(_ fret: Int) -> CGFloat {
        flip(nutX + scale * CGFloat(1 - pow(2, -Double(fret) / 12)))
    }

    func center(_ fret: Int) -> CGFloat {
        fret == 0 ? flip(labelWidth + openWidth / 2) : (wire(fret - 1) + wire(fret)) / 2
    }

    func cellWidth(_ fret: Int) -> CGFloat {
        fret == 0 ? openWidth : abs(wire(fret) - wire(fret - 1))
    }

    /// Highest string at the top, as in tab.
    func y(_ row: Int) -> CGFloat { top + CGFloat(strings - 1 - row) * rowHeight + rowHeight / 2 }
}
