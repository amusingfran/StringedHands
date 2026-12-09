import AudioCore
import StringHubDesign
import SwiftUI

/// The complete instrument stays in view as the playable zone grows.
struct FretboardNeck: View {
    let tuning: Tuning
    let level: BoardLevel
    let naming: NoteNaming
    var requestedRow: Int?
    var studying = false
    var solution: BoardAttempt?
    var pick: ((Int, Int) -> Void)?
    private let cellHeight: CGFloat = 30

    var body: some View {
        GeometryReader { geometry in
            let available = max(560, geometry.size.width - 84)
            let widths = Self.laneWidths(available)
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        Text("Fret").frame(width: 84)
                        ForEach(0...12, id: \.self) { fret in
                            Text(fret == 0 ? "Open" : "\(fret)").frame(width: widths[fret])
                        }
                    }
                    .font(.hub(13, .medium)).frame(height: 28)
                    VStack(spacing: 0) {
                        ForEach(tuning.strings.indices.reversed(), id: \.self) { row in
                            HStack(spacing: 0) {
                                let open = tuning.strings[row]
                                Text("\(tuning.strings.count - row)   \(NoteMapper.name(noteIndex: open % 12, naming: naming))\(open / 12 - 1)")
                                    .font(.display(14)).frame(width: 84, height: cellHeight)
                                    .foregroundStyle(FretboardStyle.ivory.color)
                                    .background(FretboardStyle.openLane.color)
                                    .overlay(alignment: .leading) {
                                        if row == requestedRow {
                                            Image(systemName: "arrowtriangle.right.fill")
                                                .font(.system(size: 10)).foregroundStyle(FretboardStyle.ivory.color)
                                                .padding(.leading, 5)
                                        }
                                    }
                                ForEach(0...12, id: \.self) { fret in
                                    cell(row, fret, widths[fret])
                                }
                            }
                        }
                    }.background(FretboardStyle.timber.color)
                }.background(Tokens.surfaceSubtle.color)
            }
        }
        .frame(height: 32 + CGFloat(tuning.strings.count) * cellHeight)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md))
    }

    // The fretted length halves at the octave. Keep an open-string lane for hit testing.
    private static func laneWidths(_ available: CGFloat) -> [CGFloat] {
        let open: CGFloat = 44
        let scale = (available - open) * 2
        return [open] + (1...12).map { fret in
            let lower = pow(2.0, -Double(fret - 1) / 12.0)
            let upper = pow(2.0, -Double(fret) / 12.0)
            return scale * (lower - upper)
        }
    }

    private func cell(_ row: Int, _ fret: Int, _ width: CGFloat) -> some View {
        let midi = tuning.strings[row] + fret
        let inZone = row < level.rows && fret <= level.lastFret
        let answer = solution?.string == tuning.strings.count - row && solution?.fret == fret
        let name = NoteMapper.name(noteIndex: midi % 12, naming: naming)
        let face = ZStack {
                if !inZone { FretboardStyle.openLane.color }
                if (row == level.strings / 2 && [3, 5, 7, 9].contains(fret)) ||
                    (fret == 12 && [1, level.strings - 2].contains(row)) {
                    Circle().fill(FretboardStyle.metal.color.opacity(0.75)).frame(width: 7, height: 7).offset(y: -8)
                }
                Rectangle().fill(FretboardStyle.metal.color.opacity(inZone ? 1 : 0.52))
                    .frame(height: 1 + 2 * CGFloat(tuning.strings.count - 1 - row) / CGFloat(tuning.strings.count - 1))
                if answer || (studying && inZone && level.includes(midi)) {
                    Text(name).font(.display(13)).foregroundStyle(FretboardStyle.noteInk.color)
                        .frame(minWidth: 27, minHeight: 22)
                        .background(FretboardStyle.pitches[midi % 12].color, in: Capsule())
                        .overlay { if answer { Capsule().strokeBorder(FretboardStyle.ivory.color, lineWidth: 2) } }
                }
            }
            .frame(width: width, height: cellHeight)
            .overlay(alignment: .trailing) {
                Rectangle().fill(FretboardStyle.metal.color).frame(width: fret == 0 ? 4 : 1)
            }.contentShape(Rectangle())
        return Group {
            if inZone, let pick {
                Button { pick(row, fret) } label: { face }.buttonStyle(.plain)
            } else {
                face.accessibilityElement(children: .ignore)
            }
        }
        .accessibilityLabel("String \(tuning.strings.count - row), fret \(fret)\(studying || answer ? ", " + name : "")")
    }
}

/// A ten-position scorecard keeps the last outcomes visible during the next question.
struct RoundTrail: View {
    let attempts: [BoardAttempt]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<BoardRound.length, id: \.self) { index in
                let outcome = attempts.indices.contains(index) ? attempts[index].outcome : nil
                let color = tint(outcome)
                HStack(spacing: 3) {
                    if let outcome {
                        HubIcon(outcome == .correct ? "check" : outcome == .wrong ? "x" : "timer", size: 12)
                    }
                    Text("\(index + 1)").font(.display(13))
                }
                .foregroundStyle(color).frame(maxWidth: .infinity).frame(height: 26)
                .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: Radius.xs))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Question \(index + 1), \(outcome?.rawValue ?? "unanswered")")
            }
        }
    }
    private func tint(_ outcome: BoardAttempt.Outcome?) -> Color {
        switch outcome {
        case .correct: Tokens.statusOK.color
        case .wrong: Tokens.statusDanger.color
        case .timeout: Tokens.statusWarn.color
        case nil: Tokens.inkMuted.color
        }
    }
}
