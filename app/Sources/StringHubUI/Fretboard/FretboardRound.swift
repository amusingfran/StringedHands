import AudioCore
import Foundation
import StringHubDesign

enum BoardInput: String, Codable, CaseIterable { case mouse = "Mouse", instrument = "Instrument" }

/// The seven games. Raw values are what rounds store on disk: the first and the fourth keep the names
/// version 1 wrote.
enum BoardExercise: String, Codable, CaseIterable, Identifiable {
    case notes = "Note locations"
    case name = "Name the note"
    case every = "Every position"
    case intervals = "Chord tones"
    case tab = "Read tab"
    case staff = "Read notation"
    case ear = "Play it back"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notes: "Find the note"
        case .name: "Name the note"
        case .every: "Every position"
        case .intervals: "Intervals"
        case .tab: "Read tab"
        case .staff: "Read notation"
        case .ear: "Play it back"
        }
    }

    var blurb: String {
        switch self {
        case .notes: "A note is named. Find it, or play it."
        case .name: "A dot lights up. Which note is it?"
        case .every: "Find every place one note lives."
        case .intervals: "Build an interval above a root."
        case .tab: "Read a tab phrase and play it."
        case .staff: "Read the staff, find the exact pitch."
        case .ear: "Hear a note, interval or lick. Play it back."
        }
    }

    var symbol: String {
        switch self {
        case .notes: "scope"
        case .name: "character.bubble"
        case .every: "square.grid.3x3.fill"
        case .intervals: "arrow.up.forward"
        case .tab: "list.number"
        case .staff: "music.quarternote.3"
        case .ear: "ear"
        }
    }

    var hue: Token {
        switch self {
        case .notes: Tokens.hueToday
        case .name: Tokens.hueVideos
        case .every: Tokens.hueMethods
        case .intervals: Tokens.hueStats
        case .tab: Tokens.hueTabs
        case .staff: Tokens.hueRoutines
        case .ear: Tokens.hueTools
        }
    }

    /// Games shown in the trainer. "Play it back" (ear training) is built and tested but held for version 2.0.
    static let shown: [Self] = allCases.filter { $0 != .ear }

    /// Prompts that come in phrases, one note at a time.
    var phrased: Bool { self == .tab || self == .ear }

    /// Playing a note can't tell which string it came from, nor answer "which note is this?".
    var allowsInstrument: Bool { self != .name }
}

enum BoardInterval: Int, Codable, CaseIterable {
    case minorSecond = 1, majorSecond, minorThird, majorThird, fourth, tritone, fifth
    case minorSixth, majorSixth, minorSeventh, majorSeventh, octave

    static let chordTones: [Self] = [.minorThird, .majorThird, .fifth]

    var title: String {
        switch self {
        case .minorSecond: "Minor second"
        case .majorSecond: "Major second"
        case .minorThird: "Minor third"
        case .majorThird: "Major third"
        case .fourth: "Perfect fourth"
        case .tritone: "Tritone"
        case .fifth: "Perfect fifth"
        case .minorSixth: "Minor sixth"
        case .majorSixth: "Major sixth"
        case .minorSeventh: "Minor seventh"
        case .majorSeventh: "Major seventh"
        case .octave: "Octave"
        }
    }

    var short: String {
        ["m2", "M2", "m3", "M3", "P4", "TT", "P5", "m6", "M6", "m7", "M7", "8ve"][rawValue - 1]
    }
}

struct BoardPosition: Equatable, Hashable {
    let row: Int // Index into the tuning, lowest string first.
    let fret: Int
    let midi: Int
    var key: Int { row * 64 + fret }
}

/// The part of the neck a round draws from.
struct BoardZone: Equatable {
    var rows: Set<Int>
    var lo: Int
    var hi: Int
    var naturalsOnly: Bool

    func includes(_ midi: Int) -> Bool { !naturalsOnly || Theory.naturals.contains(midi % 12) }

    func contains(_ p: BoardPosition) -> Bool {
        rows.contains(p.row) && (lo...max(lo, hi)).contains(p.fret) && includes(p.midi)
    }

    func positions(_ tuning: Tuning) -> [BoardPosition] {
        allPositions(tuning).filter { includes($0.midi) }
    }

    /// Every fret of the zone's strings, whatever the note filter, for answers that can land anywhere.
    func allPositions(_ tuning: Tuning) -> [BoardPosition] {
        tuning.strings.indices.filter { rows.contains($0) }.flatMap { row in
            (lo...max(lo, hi)).map { BoardPosition(row: row, fret: $0, midi: tuning.strings[row] + $0) }
        }
    }

    func summary(strings: Int) -> String {
        let numbers = rows.map { strings - $0 }.sorted()
        let stringText: String
        if numbers.count == strings { stringText = "All strings" }
        else if numbers.count == 1 { stringText = "String \(numbers[0])" }
        else if let a = numbers.first, let b = numbers.last, b - a + 1 == numbers.count { stringText = "Strings \(a)–\(b)" }
        else { stringText = "Strings " + numbers.map(String.init).joined(separator: ", ") }
        return "\(stringText) · frets \(lo)–\(hi) · \(naturalsOnly ? "natural notes" : "all notes")"
    }
}

/// The guided path of version 1: one more string per mastered level, then the full chromatic octave.
struct BoardLevel {
    let strings: Int
    let stage: Int // 1…strings, then the full chromatic octave.
    var rows: Int { min(stage, strings) }
    var lastFret: Int { stage == 1 ? 5 : stage > strings ? 12 : 7 }
    var seconds: Double { stage == 1 ? 12 : stage > strings ? 4 : 8 }
    var label: String { stage > strings ? "Chromatic recall" : "\(rows) string\(rows == 1 ? "" : "s")" }

    func includes(_ midi: Int) -> Bool {
        stage > strings || Theory.naturals.contains(midi % 12)
    }

    var zone: BoardZone { BoardZone(rows: Set(0..<rows), lo: 0, hi: lastFret, naturalsOnly: stage <= strings) }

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

/// The learning path: two notes on the lowest string, then more frets, more strings, all twelve notes,
/// and last a clock that gets shorter. Stages are stored as 100 + step so they never meet version 1 levels.
struct BoardPath {
    struct Step: Equatable {
        let rows: Int
        let hi: Int
        let naturals: Bool
        let seconds: Double?
    }

    static let base = 100
    static let passing = 8 // First-try answers out of `BoardRound.length`.

    static func steps(strings n: Int) -> [Step] {
        var out = [Step(rows: 1, hi: 1, naturals: true, seconds: nil), Step(rows: 1, hi: 3, naturals: true, seconds: nil),
                   Step(rows: 1, hi: 5, naturals: true, seconds: nil), Step(rows: 1, hi: 12, naturals: true, seconds: nil),
                   Step(rows: 2, hi: 5, naturals: true, seconds: nil)]
        if n >= 2 { out.append(Step(rows: 2, hi: 12, naturals: true, seconds: nil)) }
        for r in stride(from: 3, through: n, by: 1) { out.append(Step(rows: r, hi: 12, naturals: true, seconds: nil)) }
        out += [Step(rows: n, hi: 12, naturals: false, seconds: nil), Step(rows: n, hi: 12, naturals: true, seconds: 8),
                Step(rows: n, hi: 12, naturals: false, seconds: 5), Step(rows: n, hi: 12, naturals: false, seconds: 3)]
        return out.filter { $0.rows <= n }
    }

    static func zone(_ s: Step) -> BoardZone { BoardZone(rows: Set(0..<s.rows), lo: 0, hi: s.hi, naturalsOnly: s.naturals) }

    static func label(_ s: Step, tuning: Tuning, naming: NoteNaming = .anglo) -> String {
        let n = tuning.strings.count
        let where_: String
        if s.rows == 1 {
            let notes = zone(s).positions(tuning).map { BoardSpelling.name($0.midi, flat: false, naming: naming) }
            where_ = notes.count <= 4 ? notes.joined(separator: ", ") + " on string \(n)" : "String \(n), frets 0–\(s.hi)"
        } else {
            where_ = s.rows == n ? "Every string, frets 0–\(s.hi)" : "\(s.rows) lowest strings, frets 0–\(s.hi)"
        }
        var out = where_ + (s.naturals ? "" : ", all 12 notes")
        if let sec = s.seconds { out += ", \(Int(sec)) s clock" }
        return out
    }

    /// Steps passed in earlier rounds of this game, tuning and input.
    static func passed(history: [BoardResult], tuning: Tuning, input: BoardInput, exercise: BoardExercise) -> Set<Int> {
        Set(history.filter {
            $0.tuning == tuning && $0.input == input && $0.mode == exercise && $0.stage > base
                && $0.attempts.count >= BoardRound.length && $0.hits >= passing
        }.map { $0.stage - base - 1 })
    }

    /// The first step not passed yet (0-based), or the last step once all are passed.
    static func current(history: [BoardResult], tuning: Tuning, input: BoardInput, exercise: BoardExercise) -> Int {
        let done = passed(history: history, tuning: tuning, input: input, exercise: exercise)
        let all = steps(strings: tuning.strings.count)
        return all.indices.first { !done.contains($0) } ?? all.count - 1
    }

    static func setup(step i: Int, tuning: Tuning, exercise: BoardExercise, input: BoardInput) -> BoardSetup {
        let s = steps(strings: tuning.strings.count)[i]
        var out = BoardSetup(exercise: exercise, zone: zone(s), input: input, length: BoardRound.length, limit: s.seconds)
        out.stage = base + i + 1
        return out
    }
}

struct BoardAttempt: Codable {
    enum Outcome: String, Codable { case correct, wrong, timeout, assisted }
    let string: Int
    let fret: Int
    let midi: Int
    let outcome: Outcome
    let seconds: Double
    let points: Int
    var interval: BoardInterval?
    /// Wrong answers before the right one (version 3).
    var misses: Int?
}

struct BoardResult: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    let tuning: Tuning
    let stage: Int // 0 for a zone the player chose.
    let input: BoardInput
    var attempts: [BoardAttempt] = []
    // A missing exercise is the note-location game written by version 1.
    var exercise: BoardExercise?
    /// The zone and pace in words; rounds with the same text compare with each other.
    var config: String?
    var bestStreak: Int?
    var mode: BoardExercise { exercise ?? .notes }

    func comparable(to other: Self) -> Bool {
        tuning == other.tuning && stage == other.stage && input == other.input && mode == other.mode && config == other.config
    }

    var hits: Int { attempts.filter { $0.outcome == .correct }.count }
    var score: Int { attempts.reduce(0) { $0 + $1.points } }
    var accuracy: Int { hits * 100 / max(1, attempts.count) }
    var mean: Double? {
        guard hits > 0 else { return nil }
        return attempts.filter { $0.outcome == .correct }.reduce(0) { $0 + $1.seconds } / Double(hits)
    }
    var setting: String {
        if let config { return config }
        let steps = BoardPath.steps(strings: tuning.strings.count)
        if stage > BoardPath.base, stage - BoardPath.base <= steps.count {
            return "Path step \(stage - BoardPath.base) · " + BoardPath.label(steps[stage - BoardPath.base - 1], tuning: tuning)
        }
        return stage > 0 ? BoardLevel(strings: tuning.strings.count, stage: stage).label + " (guided)" : ""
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
            $0.tuning == tuning && $0.input == input && $0.mode == exercise && $0.stage > 0
                && $0.attempts.count == BoardRound.length && $0.hits >= 8
        }.map(\.stage))
        return (1...tuning.strings.count).first { !mastered.contains($0) } ?? tuning.strings.count + 1
    }

    /// Consecutive days, ending today or yesterday, with at least one finished round.
    static func dayStreak(_ history: [Self], now: Date = Date(), calendar: Calendar = .current) -> Int {
        let days = Set(history.map { calendar.startOfDay(for: $0.date) })
        var day = calendar.startOfDay(for: now)
        if !days.contains(day) { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        var count = 0
        while days.contains(day) {
            count += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }
}

/// Leitner boxes per position: a quick right answer moves a position up a box, a miss sends it back to 0.
/// Box 3 and above counts as known. Rebuilt from the saved rounds, so there is no extra file to keep in step.
enum BoardMastery {
    static let known = 3
    static let top = 5

    static func next(_ box: Int?, _ outcome: BoardAttempt.Outcome, seconds: Double) -> Int {
        switch outcome {
        case .correct: seconds <= 4 ? min(top, (box ?? 0) + 1) : max(1, box ?? 0)
        case .wrong, .timeout, .assisted: 0
        }
    }

    /// Box per position key (`BoardPosition.key`) for this tuning, oldest round first.
    static func boxes(_ history: [BoardResult], tuning: Tuning) -> [Int: Int] {
        var boxes: [Int: Int] = [:]
        let n = tuning.strings.count
        for result in history.sorted(by: { $0.date < $1.date }) where result.tuning.strings == tuning.strings {
            for a in result.attempts {
                let key = (n - a.string) * 64 + a.fret
                boxes[key] = next(boxes[key], a.outcome, seconds: a.seconds)
            }
        }
        return boxes
    }

    /// How strongly a position is pulled into the next prompt.
    static func weight(_ box: Int?) -> Double {
        guard let box else { return 5 }
        return [9, 6, 4, 2.4, 1.4, 0.8][min(top, max(0, box))]
    }
}

/// A small seeded generator, so a round can be replayed exactly in tests.
struct BoardRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64 = UInt64.random(in: 1...UInt64.max)) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Everything a round needs to know besides the tuning.
struct BoardSetup: Equatable {
    var exercise: BoardExercise = .notes
    var zone: BoardZone
    var input: BoardInput = .mouse
    /// Prompts per round; 0 is a one-minute sprint.
    var length = 20
    /// Seconds per prompt; nil means no clock.
    var limit: Double?
    /// In "Find the note", ask for a given string (otherwise anywhere in the zone).
    var askString = true
    var intervals: [BoardInterval] = BoardInterval.chordTones
    var stage = 0
    /// "Play it back": 1 note, 2 (an interval) or 3–4 (a lick).
    var earNotes = 1

    static let sprintSeconds = 60.0

    func config(strings: Int) -> String {
        var parts = [zone.summary(strings: strings)]
        parts.append(length == 0 ? "1-minute sprint" : "\(length) prompts")
        if let limit { parts.append("\(Int(limit)) s each") }
        if exercise == .notes { parts.append(askString ? "on a given string" : "anywhere") }
        if exercise == .intervals { parts.append(intervals.count == BoardInterval.chordTones.count ? "chord tones" : "all intervals") }
        if exercise == .ear { parts.append(earNotes == 1 ? "single notes" : earNotes == 2 ? "intervals" : "\(earNotes)-note licks") }
        return parts.joined(separator: " · ")
    }
}

/// What a response did to the current prompt.
enum BoardFeedback: Equatable {
    case correct(points: Int)
    case assisted
    case miss(hint: Bool)
    case found(remaining: Int) // "Every position": one more found, more to go.
    case step(remaining: Int)  // "Read tab": one note of the phrase played.
    case ignored
}

struct BoardPrompt: Equatable {
    let target: BoardPosition
    var root: BoardPosition?
    var interval: BoardInterval?
    /// Spell black keys as flats in this prompt.
    var flat = false
    var pitchClass: Int { target.midi % 12 }
}

struct BoardRound {
    static let length = 10 // Version 1 rounds.
    var result: BoardResult
    let setup: BoardSetup
    let tuning: Tuning
    let pool: [BoardPosition]
    private(set) var boxes: [Int: Int]
    private(set) var prompt: BoardPrompt?
    private(set) var start = 0.0
    private(set) var roundStart: Double?
    private(set) var misses = 0
    private(set) var found: Set<Int> = []
    private(set) var phrase: [BoardPosition] = []
    private(set) var phraseStep = 0
    private(set) var streak = 0
    private(set) var bestStreak = 0
    private(set) var ended = false
    private var retry: [(due: Int, position: BoardPosition)] = []
    private let flats: Bool?
    private var rng: BoardRandom

    var target: BoardPosition? { prompt?.target }
    var interval: BoardInterval? { prompt?.interval }
    var limit: Double? { setup.limit }
    var hintVisible: Bool { misses >= 2 }
    var complete: Bool { ended || (setup.length > 0 && result.attempts.count >= setup.length) }

    /// A version 1 round: the guided level's zone, ten prompts and its clock.
    init(tuning: Tuning, stage: Int, input: BoardInput, exercise: BoardExercise = .notes, boxes: [Int: Int] = [:], seed: UInt64? = nil) {
        let level = BoardLevel(strings: tuning.strings.count, stage: stage)
        var setup = BoardSetup(exercise: exercise, zone: level.zone, input: input, length: Self.length, limit: level.seconds)
        setup.stage = stage
        self.init(tuning: tuning, setup: setup, boxes: boxes, flats: false, seed: seed)
    }

    /// `flats`: nil mixes sharps and flats prompt by prompt. `focus` limits the round to some positions.
    init(tuning: Tuning, setup: BoardSetup, boxes: [Int: Int], flats: Bool?, focus: [BoardPosition]? = nil, seed: UInt64? = nil) {
        self.tuning = tuning
        self.setup = setup
        self.boxes = boxes
        self.flats = flats
        rng = seed.map { BoardRandom(seed: $0) } ?? BoardRandom()
        var pool = focus ?? setup.zone.positions(tuning)
        if setup.exercise == .staff {
            let fit = pool.filter { StaffMath.ledgers(midi: $0.midi, bass: tuning.instrument.isBass) <= 4 }
            if !fit.isEmpty { pool = fit }
        }
        self.pool = pool
        result = BoardResult(tuning: tuning, stage: setup.stage, input: setup.input, exercise: setup.exercise,
                             config: setup.stage > 0 ? nil : setup.config(strings: tuning.strings.count))
    }

    // MARK: Prompts

    mutating func next(at now: Double) {
        guard !complete, prompt == nil, !pool.isEmpty else { return }
        if roundStart == nil { roundStart = now }
        misses = 0
        found = []
        let flat = flats ?? Bool.random(using: &rng)
        start = now
        if setup.exercise.phrased, phraseStep < phrase.count {
            prompt = BoardPrompt(target: phrase[phraseStep], flat: flat)
            return
        }
        let position = pick()
        switch setup.exercise {
        case .intervals:
            // The drawn root first, then any other root, until some interval has an answer in the zone.
            for root in [position] + pool.shuffled(using: &rng) {
                for iv in setup.intervals.shuffled(using: &rng) {
                    if let answer = nearest(pc: (root.midi + iv.rawValue) % 12, to: root, above: root.midi) {
                        prompt = BoardPrompt(target: answer, root: root, interval: iv, flat: flat)
                        return
                    }
                }
            }
            prompt = BoardPrompt(target: position, flat: flat)
        case .tab:
            phrase = makePhrase(from: position)
            phraseStep = 0
            prompt = BoardPrompt(target: phrase[0], flat: flat)
        case .ear:
            phrase = setup.earNotes == 2 ? makeInterval(from: position) : setup.earNotes > 2 ? makePhrase(from: position, count: setup.earNotes) : [position]
            phraseStep = 0
            prompt = BoardPrompt(target: phrase[0], flat: flat)
        default:
            prompt = BoardPrompt(target: position, flat: flat)
        }
    }

    /// Missed positions come back three prompts later; otherwise weaker positions are drawn more often.
    private mutating func pick() -> BoardPosition {
        let done = result.attempts.count
        if let i = retry.firstIndex(where: { $0.due <= done }) { return retry.remove(at: i).position }
        let last = result.attempts.last.map { (tuning.strings.count - $0.string) * 64 + $0.fret }
        let candidates = pool.count > 1 ? pool.filter { $0.key != last } : pool
        let weights = candidates.map { BoardMastery.weight(boxes[$0.key]) }
        var roll = Double.random(in: 0..<weights.reduce(0, +), using: &rng)
        for (c, w) in zip(candidates, weights) {
            roll -= w
            if roll < 0 { return c }
        }
        return candidates[candidates.count - 1]
    }

    /// The closest position (in frets, then strings) with this pitch class, above `above` when given.
    private func nearest(pc: Int, to root: BoardPosition, above: Int? = nil) -> BoardPosition? {
        setup.zone.allPositions(tuning)
            .filter { p in p.midi % 12 == pc && p != root && (above.map { p.midi > $0 } ?? true) }
            .min { a, b in
                let da = abs(a.fret - root.fret) * 2 + abs(a.row - root.row), db = abs(b.fret - root.fret) * 2 + abs(b.row - root.row)
                return da != db ? da < db : a.midi < b.midi
            }
    }

    /// Four notes that move like a line: neighbouring strings, at most two frets apart.
    private mutating func makePhrase(from first: BoardPosition, count: Int = 4) -> [BoardPosition] {
        var out = [first]
        while out.count < count {
            let prev = out[out.count - 1]
            let steps = pool.filter { abs($0.row - prev.row) <= 1 && abs($0.fret - prev.fret) <= 2 && $0 != prev }
            guard let step = steps.randomElement(using: &rng) else { break }
            out.append(step)
        }
        return out
    }

    /// Two different pitches no more than an octave apart.
    private mutating func makeInterval(from first: BoardPosition) -> [BoardPosition] {
        let seconds = pool.filter { $0.midi != first.midi && abs($0.midi - first.midi) <= 12 }
        return [first] + (seconds.randomElement(using: &rng).map { [$0] } ?? [])
    }

    // MARK: Answers

    /// Positions that answer the current prompt.
    var answers: [BoardPosition] {
        guard let p = prompt else { return [] }
        let zone = setup.zone.allPositions(tuning)
        switch setup.exercise {
        case .notes:
            return zone.filter { $0.midi % 12 == p.pitchClass && (!setup.askString || $0.row == p.target.row) }
        case .name, .tab: return [p.target]
        case .every, .intervals: return zone.filter { $0.midi % 12 == p.pitchClass && $0 != p.root }
        case .staff, .ear: return zone.filter { $0.midi == p.target.midi }
        }
    }

    mutating func respond(position: BoardPosition, at now: Double) -> BoardFeedback {
        guard prompt != nil, !complete else { return .ignored }
        let ok = answers.contains(position)
        if setup.exercise == .every {
            guard ok else { return miss() }
            guard !found.contains(position.key) else { return .ignored }
            found.insert(position.key)
            let left = answers.filter { !found.contains($0.key) }.count
            return left == 0 ? settle(at: now, position: position) : .found(remaining: left)
        }
        return ok ? settle(at: now, position: position) : miss()
    }

    mutating func respond(pitchClass: Int, at now: Double) -> BoardFeedback {
        guard let p = prompt, !complete else { return .ignored }
        return pitchClass == p.pitchClass ? settle(at: now, position: p.target) : miss()
    }

    /// "Every position" on the instrument goes string by string, low string first,
    /// because a played note can't tell which string it came from.
    var everyNext: BoardPosition? {
        answers.filter { !found.contains($0.key) }.min { ($0.row, $0.fret) < ($1.row, $1.fret) }
    }

    /// A note from the instrument: the octave matters when the prompt shows one (tab, staff, every).
    mutating func respond(midi: Int, at now: Double) -> BoardFeedback {
        guard let p = prompt, !complete else { return .ignored }
        if setup.exercise == .every {
            guard let next = everyNext else { return .ignored }
            return midi == next.midi ? respond(position: next, at: now) : miss()
        }
        let exact = setup.exercise == .tab || setup.exercise == .staff || setup.exercise == .ear
        let ok = exact ? midi == p.target.midi : midi % 12 == p.pitchClass
        return ok ? settle(at: now, position: p.target) : miss()
    }

    private mutating func miss() -> BoardFeedback {
        misses += 1
        streak = 0
        return .miss(hint: misses >= 2)
    }

    /// Version 1 answers: one response settles the prompt, right or wrong.
    mutating func answer(correct: Bool, at now: Double) {
        guard let p = prompt else { return }
        let elapsed = max(0, now - start)
        if let limit, elapsed >= limit { record(.timeout, p.target, elapsed: limit) }
        else if correct { _ = settle(at: now, position: p.target) }
        else { record(.wrong, p.target, elapsed: elapsed) }
    }

    mutating func timeout(at now: Double) {
        guard let p = prompt else { return }
        record(.timeout, p.target, elapsed: limit ?? max(0, now - start))
    }

    /// End a sprint: an open prompt is dropped, not counted.
    mutating func end() {
        prompt = nil
        phrase = []
        phraseStep = 0
        ended = true
    }

    private mutating func settle(at now: Double, position: BoardPosition) -> BoardFeedback {
        guard let p = prompt else { return .ignored }
        let elapsed = limit.map { min($0, max(0, now - start)) } ?? max(0, now - start)
        let outcome: BoardAttempt.Outcome = misses == 0 ? .correct : .assisted
        // "Find the note" anywhere: credit the position actually found.
        let place = setup.exercise == .notes && !setup.askString ? position : p.target
        let points = record(outcome, place, elapsed: elapsed)
        if setup.exercise.phrased, !phrase.isEmpty { return .step(remaining: phrase.count - phraseStep) }
        return outcome == .correct ? .correct(points: points) : .assisted
    }

    @discardableResult
    private mutating func record(_ outcome: BoardAttempt.Outcome, _ position: BoardPosition, elapsed: Double) -> Int {
        var points = 0
        switch outcome {
        case .correct:
            streak += 1
            bestStreak = max(bestStreak, streak)
            let speed = limit.map { 1 - elapsed / $0 } ?? max(0, 1 - elapsed / 8)
            points = 100 + Int(900 * speed)
        case .assisted: points = 20
        case .wrong, .timeout: streak = 0
        }
        if outcome != .correct, !retry.contains(where: { $0.position == position }) {
            retry.append((due: result.attempts.count + 3, position: position))
        }
        boxes[position.key] = BoardMastery.next(boxes[position.key], outcome, seconds: elapsed)
        result.attempts.append(.init(string: tuning.strings.count - position.row, fret: position.fret, midi: position.midi,
                                     outcome: outcome, seconds: elapsed, points: points, interval: prompt?.interval,
                                     misses: misses))
        result.bestStreak = bestStreak
        if setup.exercise.phrased, !phrase.isEmpty {
            phraseStep += 1
            if phraseStep >= phrase.count || complete { phrase = []; phraseStep = 0 }
        }
        prompt = nil
        misses = 0
        found = []
        return points
    }
}

/// Require a release and a continuous reading before accepting a new physical answer.
struct BoardPitchGate {
    private var released = false
    private var candidate: Int?
    private var since = 0.0
    private var last: Int?

    mutating func ingest(_ frequency: Double?, a4: Double, at now: Double) -> Int? {
        guard let frequency else { released = true; candidate = nil; return nil }
        guard let reading = NoteMapper.reading(frequency: frequency, a4: a4),
              abs(reading.cents) <= 40 else { candidate = nil; return nil }
        if candidate != reading.midi { candidate = reading.midi; since = now }
        // A new pitch counts once it holds; the same pitch again needs a pause first.
        guard now - since >= 0.1, released || reading.midi != last else { return nil }
        released = false
        last = reading.midi
        return reading.midi
    }
}

/// Note names for prompts, with the accidental the prompt asks for.
enum BoardSpelling {
    static let anglo = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    static let angloFlat = ["C", "D♭", "D", "E♭", "E", "F", "G♭", "G", "A♭", "A", "B♭", "B"]
    static let latin = ["Do", "Do♯", "Re", "Re♯", "Mi", "Fa", "Fa♯", "Sol", "Sol♯", "La", "La♯", "Si"]
    static let latinFlat = ["Do", "Re♭", "Re", "Mi♭", "Mi", "Fa", "Sol♭", "Sol", "La♭", "La", "Si♭", "Si"]

    static func name(_ midi: Int, flat: Bool, naming: NoteNaming) -> String {
        let i = ((midi % 12) + 12) % 12
        return naming == .anglo ? (flat ? angloFlat : anglo)[i] : (flat ? latinFlat : latin)[i]
    }

    static func both(_ pc: Int, naming: NoteNaming) -> String {
        let a = name(pc, flat: false, naming: naming), b = name(pc, flat: true, naming: naming)
        return a == b ? a : "\(a) \(b)"
    }

    /// Words for the spoken prompt, e.g. "B flat".
    static func spoken(_ midi: Int, flat: Bool, naming: NoteNaming) -> String {
        name(midi, flat: flat, naming: naming)
            .replacingOccurrences(of: "♯", with: naming == .anglo ? " sharp" : " sostenido")
            .replacingOccurrences(of: "♭", with: naming == .anglo ? " flat" : " bemol")
    }
}

/// Where a note sits on a guitar or bass staff. Both clefs carry the "8" below: guitar and bass sound an
/// octave lower than written, so the written pitch is one octave up.
enum StaffMath {
    /// Diatonic steps above the bottom line (0 = on the bottom line, 1 = the first space…).
    static func step(midi: Int, flat: Bool, bass: Bool) -> Int {
        let written = midi + 12
        let pc = written % 12
        let letter = flat ? [0, 1, 1, 2, 2, 3, 4, 4, 5, 5, 6, 6][pc] : [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6][pc]
        let diatonic = (written / 12 - 1) * 7 + letter
        // Bottom line: E4 in the treble clef, G2 in the bass clef.
        return diatonic - (bass ? 18 : 30)
    }

    static func ledgers(midi: Int, bass: Bool) -> Int {
        let s = step(midi: midi, flat: false, bass: bass)
        return s < 0 ? -s / 2 : s > 8 ? (s - 8) / 2 : 0
    }
}

extension Instrument {
    var isBass: Bool { rawValue.hasPrefix("bass") }
}
