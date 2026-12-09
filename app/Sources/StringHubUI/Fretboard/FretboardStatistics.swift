import AudioCore
import Charts
import StringHubDesign
import SwiftUI

struct BoardWeakSpot: Identifiable {
    let string: Int
    let fret: Int
    let midi: Int
    let misses: Int
    let attempts: Int
    var id: Int { string * 128 + fret }

    static func ranked(_ attempts: [BoardAttempt]) -> [Self] {
        Dictionary(grouping: attempts) { $0.string * 128 + $0.fret }.values.compactMap { group in
            let misses = group.filter { $0.outcome != .correct }.count
            guard let first = group.first, misses > 0 else { return nil }
            return Self(string: first.string, fret: first.fret, midi: first.midi, misses: misses, attempts: group.count)
        }.sorted {
            if $0.misses != $1.misses { return $0.misses > $1.misses }
            if $0.attempts != $1.attempts { return $0.attempts < $1.attempts }
            return $0.id < $1.id
        }
    }
}

struct BoardReview: View {
    let result: BoardResult
    let history: [BoardResult]
    let naming: NoteNaming
    var cumulative = false

    var body: some View {
        let comparable = history.filter { result.comparable(to: $0) && $0.date <= result.date }
        let previous = comparable.first { $0.id != result.id }
        let spots = BoardWeakSpot.ranked(cumulative ? comparable.flatMap(\.attempts) : result.attempts)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 24) {
                metric("Accuracy", "\(result.hits * 100 / max(1, result.attempts.count))%")
                metric("Mean correct time", result.mean.map { String(format: "%.1f s", $0) } ?? "—")
                metric("Score change", previous.map { String(format: "%+d", result.score - $0.score) } ?? "—")
            }
            if let previous {
                Text("Previous comparable round · \(previous.date.formatted()) · \(previous.score) pts")
            } else { Text("First round at this setting") }
            Hairline()
            Text(cumulative ? "Positions to revisit across rounds" : "Positions to revisit").font(.hub(16, .semibold))
            if spots.isEmpty { Text("Every position answered correctly.") }
            ForEach(spots.prefix(3)) { spot in
                HStack {
                    Text(NoteMapper.name(noteIndex: spot.midi % 12, naming: naming) + String(spot.midi / 12 - 1))
                        .font(.display(15)).frame(width: 48)
                        .foregroundStyle(FretboardStyle.noteInk.color)
                        .background(FretboardStyle.pitches[spot.midi % 12].color, in: Capsule())
                    Text("String \(spot.string) · fret \(spot.fret)")
                    Spacer()
                    Text("\(spot.misses)/\(spot.attempts) missed").monospacedDigit()
                }
            }
        }.font(.hub(14)).padding(16)
            .background(Tokens.surfacePanel.color, in: RoundedRectangle(cornerRadius: Radius.md))
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.hub(13)).foregroundStyle(Tokens.inkMuted.color)
            Text(value).font(.display(22))
        }
    }
}

struct FretboardStatistics: View {
    let folder: URL
    @Environment(SessionStore.self) private var session
    @State private var history: [BoardResult] = []
    @State private var error: String?
    @State private var selection: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Hairline()
            Text("Fretboard trainer").font(.display(20))
            if let error { Text(error) }
            else if let entry = history.first(where: { $0.id == selection }) ?? history.first {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("Round", selection: $selection) {
                            ForEach(history) { item in
                                Text("\(item.date.formatted()) · \(item.score) pts").tag(Optional(item.id))
                            }
                        }
                        Text("\(entry.tuning.name) · \(entry.mode.rawValue) · level \(entry.stage) · \(entry.input.rawValue)")
                        let series = history.filter { entry.comparable(to: $0) && $0.date <= entry.date }.prefix(12).reversed()
                        Text("Score over \(series.count) comparable rounds").font(.hub(15, .semibold))
                        Chart(Array(series)) { point in
                            BarMark(x: .value("Round", point.date), y: .value("Points", point.score))
                                .foregroundStyle(Tokens.accentSignal.color)
                                .accessibilityLabel(point.date.formatted()).accessibilityValue("\(point.score) points")
                        }.frame(height: 100)
                        BoardReview(result: entry, history: history, naming: session.tuner.naming, cumulative: true)
                    }.padding(.trailing, 4)
                }
            } else { Text("Finish a fretboard round to see your progress here.") }
        }
        .task(id: folder) {
            do { history = try BoardResult.history(in: folder); selection = history.first?.id; error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}
