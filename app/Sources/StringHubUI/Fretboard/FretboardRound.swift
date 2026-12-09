import AudioCore
import Foundation

enum BoardInput: String, Codable, CaseIterable { case mouse = "Mouse", instrument = "Instrument" }

enum BoardExercise: String, Codable, CaseIterable {
    case notes = "Note locations", intervals = "Chord tones"
}

enum BoardInterval: Int, Codable, CaseIterable {
    case minorThird = 3, majorThird = 4, fifth = 7

    var title: String {
        switch self {
        case .minorThird: "Minor third"
        case .majorThird: "Major third"
        case .fifth: "Perfect fifth"
        }
    }
}

struct BoardPosition: Equatable {
    let row: Int // Index into the tuning, lowest string first.
    let fret: Int
    let midi: Int
}

struct BoardLevel {
    let strings: Int
    let stage: Int // 1…strings, then the full chromatic octave.
    var rows: Int { min(stage, strings) }
    var lastFret: Int { stage == 1 ? 5 : stage > strings ? 12 : 7 }
    var seconds: Double { stage == 1 ? 12 : stage > strings ? 4 : 8 }
    var label: String { stage > strings ? "Chromatic recall" : "\(rows) string\(rows == 1 ? "" : "s")" }

    func includes(_ midi: Int) -> Bool {
        stage > strings || [0, 2, 4, 5, 7, 9, 11].contains(midi % 12)
    }

    func positions(_ tuning: Tuning) -> [BoardPosition] {
        tuning.strings.prefix(rows).enumerated().flatMap { row, open in
            (0...lastFret).compactMap { fret in
                let midi = open + fret
                guard includes(midi) else { return nil }
                return BoardPosition(row: row, fret: fret, midi: midi)
            }
        }
    }
}

struct BoardAttempt: Codable {
    enum Outcome: String, Codable { case correct, wrong, timeout }
    let string: Int
    let fret: Int
    let midi: Int
    let outcome: Outcome
    let seconds: Double
    let points: Int
    var interval: BoardInterval?
}

struct BoardResult: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    let tuning: Tuning
    let stage: Int
    let input: BoardInput
    var attempts: [BoardAttempt] = []
    // A missing exercise is the note-location game written by version 1.
    var exercise: BoardExercise?
    var mode: BoardExercise { exercise ?? .notes }

    func comparable(to other: Self) -> Bool {
        tuning == other.tuning && stage == other.stage && input == other.input && mode == other.mode
    }

    var hits: Int { attempts.filter { $0.outcome == .correct }.count }
    var score: Int { attempts.reduce(0) { $0 + $1.points } }
    var mean: Double? {
        guard hits > 0 else { return nil }
        return attempts.filter { $0.outcome == .correct }.reduce(0) { $0 + $1.seconds } / Double(hits)
    }

    static func directory(_ root: URL) -> URL { root.appending(path: "Journal/Fretboard") }
    func save(in root: URL) throws {
        let dir = Self.directory(root)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: dir.appending(path: "\(id).json"), options: .atomic)
    }
    static func history(in root: URL) throws -> [Self] {
        let dir = directory(root)
        guard FileManager.default.fileExists(atPath: dir.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .map { try JSONDecoder().decode(Self.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
    }
    static func guidedStage(history: [Self], tuning: Tuning, input: BoardInput, exercise: BoardExercise = .notes) -> Int {
        let mastered = Set(history.filter {
            $0.tuning == tuning && $0.input == input && $0.mode == exercise && $0.attempts.count == BoardRound.length && $0.hits >= 8
        }.map(\.stage))
        return (1...tuning.strings.count).first { !mastered.contains($0) } ?? tuning.strings.count + 1
    }
}

struct BoardRound {
    static let length = 10
    var result: BoardResult
    let level: BoardLevel
    private var deck: [BoardPosition] = []
    private(set) var target: BoardPosition?
    private(set) var interval: BoardInterval?
    private(set) var start = 0.0
    var complete: Bool { result.attempts.count == Self.length }

    init(tuning: Tuning, stage: Int, input: BoardInput, exercise: BoardExercise = .notes) {
        level = BoardLevel(strings: tuning.strings.count, stage: stage)
        result = BoardResult(tuning: tuning, stage: stage, input: input, exercise: exercise)
    }

    mutating func next(at now: Double) {
        guard !complete, target == nil else { return }
        if deck.isEmpty {
            deck = level.positions(result.tuning).shuffled()
            if deck.count > 1, let last = result.attempts.last, let next = deck.last,
               last.string == level.strings - next.row, last.fret == next.fret {
                deck.swapAt(0, deck.count - 1)
            }
        }
        target = deck.popLast()
        interval = result.mode == .intervals ? BoardInterval.allCases.randomElement() : nil
        start = now
    }

    mutating func answer(correct: Bool, at now: Double) {
        guard let target else { return }
        let elapsed = min(level.seconds, max(0, now - start))
        let outcome: BoardAttempt.Outcome = elapsed >= level.seconds ? .timeout : correct ? .correct : .wrong
        let points = outcome == .correct ? 100 + Int(900 * (1 - elapsed / level.seconds)) : 0
        result.attempts.append(.init(string: level.strings - target.row, fret: target.fret, midi: target.midi,
                                     outcome: outcome, seconds: elapsed, points: points, interval: interval))
        self.target = nil
    }
}

/// Require a release and a continuous reading before accepting a new physical answer.
struct BoardPitchGate {
    private var released = false
    private var candidate: Int?
    private var since = 0.0

    mutating func ingest(_ frequency: Double?, a4: Double, at now: Double) -> Int? {
        guard let frequency else { released = true; candidate = nil; return nil }
        guard released, let reading = NoteMapper.reading(frequency: frequency, a4: a4),
              abs(reading.cents) <= 35 else { candidate = nil; return nil }
        if candidate != reading.midi { candidate = reading.midi; since = now }
        guard now - since >= 0.1 else { return nil }
        released = false
        return reading.midi
    }
}
