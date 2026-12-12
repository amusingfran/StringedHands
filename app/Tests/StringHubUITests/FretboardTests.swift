import Foundation
import Testing
@testable import StringHubUI
import AudioCore

@Suite struct FretboardTests {
    @MainActor @Test func feedbackUsesBundledTemplatesAndHonorsReducedMotion() throws {
        let view = CueImageView()
        view.wantsLayer = true
        for symbol in FretboardCue.Symbol.allCases {
            view.show(symbol, reduceMotion: false)
            let image = try #require(view.image)
            #expect(image.isTemplate && image.isValid)
            #expect(view.layer?.animation(forKey: "reveal")?.duration == 0.15)
            view.show(symbol, reduceMotion: true)
            #expect(view.layer?.animationKeys()?.isEmpty != false)
        }
        view.show(.position, reduceMotion: true)
        #expect(view.layer?.animationKeys()?.isEmpty != false)
    }

    @Test func curriculaAndOctaves() {
        for tuning in Tuning.factory {
            let strings = tuning.strings.count
            for stage in 1...(strings + 1) {
                let level = BoardLevel(strings: strings, stage: stage)
                let positions = level.positions(tuning)
                #expect(Set(positions.map(\.row)).count == min(stage, strings))
                #expect(positions.allSatisfy { $0.midi == tuning.strings[$0.row] + $0.fret })
                if stage > strings { #expect(positions.count == 13 * strings) }
            }
        }
    }

    @Test func scoringAndHistory() throws {
        let tuning = Tuning.defaultTuning(for: .bass6)
        var round = BoardRound(tuning: tuning, stage: 1, input: .mouse)
        for i in 0..<10 {
            let start = Double(i * 15)
            round.next(at: start)
            let time = i == 9 ? 12.0 : Double(i)
            round.answer(correct: i != 8, at: start + time)
            round.answer(correct: true, at: start + time)
        }
        #expect(round.complete)
        let result = round.result
        #expect(result.hits == 8)
        #expect(result.attempts[0].points > result.attempts[1].points)
        #expect(result.attempts[8].outcome == .wrong)
        #expect(result.attempts[9].outcome == .timeout)
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try result.save(in: dir)
        try result.save(in: dir)
        let history = try BoardResult.history(in: dir)
        #expect(history.count == 1)
        #expect(BoardResult.guidedStage(history: history, tuning: tuning, input: .mouse) == 2)
        #expect(BoardResult.guidedStage(history: history, tuning: tuning, input: .instrument) == 1)
    }

    @Test func heldNoteNeedsReleaseAndStableOctave() {
        var gate = BoardPitchGate()
        #expect(gate.ingest(440, a4: 440, at: 0) == nil)
        #expect(gate.ingest(nil, a4: 440, at: 1) == nil)
        #expect(gate.ingest(440, a4: 440, at: 2) == nil)
        #expect(gate.ingest(880, a4: 440, at: 2.09) == nil)
        #expect(gate.ingest(880, a4: 440, at: 2.21) == 81)
        #expect(gate.ingest(880, a4: 440, at: 3) == nil)
    }
}

@Suite struct FretboardV2Tests {
    @Test func readsAnActualV1ShapeWithoutModeOrInterval() throws {
        let json = """
        {"id":"E18493BB-5B06-44F5-AD0C-8912B347EC76","date":10,"stage":1,"input":"Mouse",
        "tuning":{"id":"factory.guitar6.standard","name":"Standard (EADGBE)","instrument":"guitar6",
        "strings":[40,45,50,55,59,64],"isFactory":true},"attempts":[{"string":6,"fret":3,"midi":43,
        "outcome":"correct","seconds":3,"points":775}]}
        """
        let old = try JSONDecoder().decode(BoardResult.self, from: Data(json.utf8))
        #expect(old.mode == .notes && old.score == 775 && old.attempts.first?.interval == nil)
        let tuning = old.tuning
        var round = BoardRound(tuning: tuning, stage: 1, input: .mouse, exercise: .intervals)
        for _ in 0..<10 {
            round.next(at: 0)
            let interval = try #require(round.interval)
            #expect([3, 4, 7].contains(interval.rawValue))
            round.answer(correct: true, at: 3)
            #expect(round.result.attempts.last?.interval == interval)
        }
        let restored = try JSONDecoder().decode(BoardResult.self, from: JSONEncoder().encode(round.result))
        #expect(restored.mode == .intervals && restored.score == 7750)
        #expect(!old.comparable(to: restored))
        #expect(BoardResult.guidedStage(history: [restored], tuning: tuning, input: .mouse) == 1)
        #expect(BoardResult.guidedStage(history: [restored], tuning: tuning, input: .mouse, exercise: .intervals) == 2)
    }

    @Test func weakSpotsCountTimeoutsAndPreserveStringIdentity() {
        let first = BoardAttempt(string: 6, fret: 5, midi: 45, outcome: .timeout, seconds: 8, points: 0)
        let second = BoardAttempt(string: 5, fret: 0, midi: 45, outcome: .wrong, seconds: 2, points: 0)
        let spots = BoardWeakSpot.ranked([first, second, first])
        #expect(spots.map(\.string) == [6, 5])
        #expect(spots.map(\.misses) == [2, 1])
    }

    @Test func noteLabelsHaveAAContrast() {
        for color in FretboardStyle.pitches {
            #expect(color.light.contrast(FretboardStyle.noteInk.light) >= 4.5)
            #expect(color.dark.contrast(FretboardStyle.noteInk.dark) >= 4.5)
        }
    }

    @MainActor @Test func deadlineRespectsReducedMotion() {
        let track = ClockTrack()
        let start = ProcessInfo.processInfo.systemUptime
        track.configure(start: start, duration: 8, reduced: false, secondsLeft: 8)
        #expect(track.fill.animation(forKey: "deadline") != nil)
        track.configure(start: start, duration: 8, reduced: true, secondsLeft: 4)
        #expect(track.fill.animation(forKey: "deadline") == nil)
        #expect(track.fill.transform.m11 == 0.5)
    }
}

@Suite struct FretboardV3Tests {
    let tuning = Tuning.defaultTuning(for: .guitar6)
    func setup(_ e: BoardExercise, rows: Set<Int> = Set(0..<6), lo: Int = 0, hi: Int = 7, naturals: Bool = true, length: Int = 20) -> BoardSetup {
        BoardSetup(exercise: e, zone: BoardZone(rows: rows, lo: lo, hi: hi, naturalsOnly: naturals), length: length)
    }

    @Test func findTheNoteAcceptsAnyOctaveOnTheAskedString() throws {
        var r = BoardRound(tuning: tuning, setup: setup(.notes, hi: 12), boxes: [:], flats: false, seed: 1)
        r.next(at: 0)
        let p = try #require(r.prompt)
        #expect(r.answers.allSatisfy { $0.row == p.target.row && $0.midi % 12 == p.pitchClass })
        #expect(r.answers.contains(p.target))
        let other = try #require(BoardZone(rows: [p.target.row], lo: 0, hi: 12, naturalsOnly: false).allPositions(tuning)
            .first { $0.midi % 12 != p.pitchClass })
        #expect(r.respond(position: other, at: 1) == .miss(hint: false))
        #expect(r.respond(position: other, at: 1.5) == .miss(hint: true))
        #expect(r.hintVisible)
        #expect(r.respond(position: r.answers.last!, at: 2) == .assisted)
        #expect(r.result.attempts.last?.outcome == .assisted && r.result.attempts.last?.misses == 2)
    }

    @Test func instrumentAnswersIgnoreOctaveExceptForReading() throws {
        var notes = BoardRound(tuning: tuning, setup: setup(.notes), boxes: [:], flats: false, seed: 2)
        notes.next(at: 0)
        let p = try #require(notes.prompt)
        guard case .correct = notes.respond(midi: p.target.midi + 12, at: 1) else { Issue.record("octave up should count"); return }
        var staff = BoardRound(tuning: tuning, setup: setup(.staff), boxes: [:], flats: false, seed: 2)
        staff.next(at: 0)
        let s = try #require(staff.prompt)
        #expect(staff.respond(midi: s.target.midi + 12, at: 1) == .miss(hint: false))
        #expect(staff.respond(midi: s.target.midi, at: 2) == .assisted) // Right, after one miss.
    }

    @Test func everyPositionNeedsAllOfThem() throws {
        var r = BoardRound(tuning: tuning, setup: setup(.every, hi: 12), boxes: [:], flats: false, seed: 3)
        r.next(at: 0)
        let answers = r.answers
        #expect(answers.count >= 6) // Every natural appears at least once per string in 13 frets.
        for (i, a) in answers.enumerated() {
            let f = r.respond(position: a, at: Double(i))
            if i < answers.count - 1 { #expect(f == .found(remaining: answers.count - i - 1)) }
            else { guard case .correct = f else { Issue.record("last one settles the prompt"); return } }
        }
        #expect(r.result.attempts.count == 1)
    }

    @Test func everyPositionOnTheInstrumentGoesStringByString() throws {
        var r = BoardRound(tuning: tuning, setup: setup(.every, hi: 12), boxes: [:], flats: false, seed: 3)
        r.next(at: 0)
        let total = r.answers.count
        let first = try #require(r.everyNext)
        #expect(r.answers.allSatisfy { first.row <= $0.row })
        #expect(r.respond(midi: first.midi + 12, at: 1) == .miss(hint: false)) // Right name, wrong octave.
        var t = 2.0
        while let next = r.everyNext {
            _ = r.respond(midi: next.midi, at: t); t += 1
        }
        #expect(r.found.count == total || r.prompt == nil)
        #expect(r.result.attempts.count == 1)
    }

    @Test func pitchGateTakesNewNotesWithoutAPause() {
        var g = BoardPitchGate()
        let e2 = 82.41, a2 = 110.0
        #expect(g.ingest(e2, a4: 440, at: 0) == nil)
        #expect(g.ingest(e2, a4: 440, at: 0.12) == 40)
        #expect(g.ingest(e2, a4: 440, at: 0.5) == nil)   // Still ringing: not a second answer.
        #expect(g.ingest(a2, a4: 440, at: 0.6) == nil)
        #expect(g.ingest(a2, a4: 440, at: 0.72) == 45)   // A new pitch counts once it holds.
        #expect(g.ingest(nil, a4: 440, at: 0.9) == nil)
        #expect(g.ingest(a2, a4: 440, at: 1.0) == nil)
        #expect(g.ingest(a2, a4: 440, at: 1.12) == 45)   // The same pitch again after a pause.
    }

    @Test func learningPathStartsWithTwoNotesAndEndsOnTheClock() throws {
        let steps = BoardPath.steps(strings: 6)
        #expect(BoardPath.zone(steps[0]).positions(tuning).map(\.midi) == [40, 41]) // E and F on the low string.
        #expect(steps.first?.seconds == nil && steps.last?.seconds == 3)
        #expect(steps.map(\.rows) == steps.map(\.rows).sorted())
        var s = BoardPath.setup(step: 0, tuning: tuning, exercise: .notes, input: .instrument)
        #expect(s.stage == BoardPath.base + 1 && s.length == BoardRound.length)
        var r = BoardRound(tuning: tuning, setup: s, boxes: [:], flats: false, seed: 9)
        for i in 0..<BoardRound.length {
            r.next(at: Double(i * 10))
            let p = try #require(r.prompt)
            _ = r.respond(midi: p.target.midi, at: Double(i * 10) + 1)
        }
        #expect(BoardPath.current(history: [r.result], tuning: tuning, input: .instrument, exercise: .notes) == 1)
        #expect(BoardPath.current(history: [r.result], tuning: tuning, input: .mouse, exercise: .notes) == 0)
        s.stage = 0
        #expect(BoardPath.label(steps[0], tuning: tuning) == "E, F on string 6")
    }

    @Test func earLicksArePlayedBackNoteByNote() throws {
        var s = setup(.ear, hi: 12)
        s.earNotes = 4
        s.input = .instrument
        var r = BoardRound(tuning: tuning, setup: s, boxes: [:], flats: false, seed: 5)
        r.next(at: 0)
        let lick = r.phrase
        #expect(lick.count >= 2 && lick.count <= 4)
        #expect(r.respond(midi: lick[0].midi + 12, at: 0.5) == .miss(hint: false)) // Octave counts.
        for (i, n) in lick.enumerated() {
            if i > 0 { r.next(at: Double(i)) }
            #expect(r.prompt?.target == n)
            _ = r.respond(midi: n.midi, at: Double(i) + 0.5)
        }
        #expect(r.result.attempts.count == lick.count)
        s.earNotes = 2
        var iv = BoardRound(tuning: tuning, setup: s, boxes: [:], flats: false, seed: 6)
        iv.next(at: 0)
        #expect(iv.phrase.count == 2 && iv.phrase[0].midi != iv.phrase[1].midi && abs(iv.phrase[0].midi - iv.phrase[1].midi) <= 12)
    }

    @Test func nameTheNoteByPitchClass() throws {
        var r = BoardRound(tuning: tuning, setup: setup(.name), boxes: [:], flats: true, seed: 4)
        r.next(at: 0)
        let p = try #require(r.prompt)
        #expect(r.respond(pitchClass: (p.pitchClass + 1) % 12, at: 1) == .miss(hint: false))
        #expect(r.respond(pitchClass: p.pitchClass, at: 2) == .assisted)
    }

    @Test func intervalsAlwaysHaveAnAnswerAboveTheRoot() throws {
        var s = setup(.intervals, rows: [0], lo: 0, hi: 5, length: 40)
        s.intervals = BoardInterval.allCases
        var r = BoardRound(tuning: tuning, setup: s, boxes: [:], flats: false, seed: 5)
        for i in 0..<40 {
            r.next(at: Double(i))
            let p = try #require(r.prompt)
            let root = try #require(p.root), iv = try #require(p.interval)
            #expect(p.target.midi > root.midi && (p.target.midi - root.midi) % 12 == iv.rawValue % 12)
            _ = r.respond(position: p.target, at: Double(i) + 1)
        }
        #expect(r.complete && r.result.hits == 40)
    }

    @Test func tabPhrasesMoveStepwiseAndCountEachNote() throws {
        var r = BoardRound(tuning: tuning, setup: setup(.tab, length: 8), boxes: [:], flats: false, seed: 6)
        r.next(at: 0)
        let phrase = r.phrase
        #expect(phrase.count == 4)
        for (a, b) in zip(phrase, phrase.dropFirst()) { #expect(abs(a.row - b.row) <= 1 && abs(a.fret - b.fret) <= 2) }
        #expect(r.respond(position: phrase[0], at: 1) == .step(remaining: 3))
        for (i, n) in phrase.enumerated().dropFirst() {
            r.next(at: Double(i))
            #expect(r.prompt?.target == n)
            _ = r.respond(midi: n.midi, at: Double(i) + 0.5)
        }
        #expect(r.result.attempts.count == 4 && r.phrase.isEmpty)
    }

    @Test func missesComeBackWithinTheRound() throws {
        var r = BoardRound(tuning: tuning, setup: setup(.notes, hi: 12, length: 10), boxes: [:], flats: false, seed: 7)
        r.next(at: 0)
        let missed = try #require(r.prompt?.target)
        r.timeout(at: 9)
        var seen = false
        for i in 1..<6 {
            r.next(at: Double(i * 10))
            if r.prompt?.target == missed { seen = true; break }
            _ = r.respond(position: r.answers[0], at: Double(i * 10) + 1)
        }
        #expect(seen)
    }

    @Test func masteryClimbsWithQuickAnswersAndDropsOnMisses() {
        #expect(BoardMastery.next(nil, .correct, seconds: 2) == 1)
        #expect(BoardMastery.next(4, .correct, seconds: 2) == 5)
        #expect(BoardMastery.next(5, .correct, seconds: 2) == 5)
        #expect(BoardMastery.next(3, .correct, seconds: 6) == 3)
        #expect(BoardMastery.next(4, .timeout, seconds: 8) == 0)
        #expect(BoardMastery.weight(0) > BoardMastery.weight(nil) && BoardMastery.weight(nil) > BoardMastery.weight(5))
        let a = BoardAttempt(string: 6, fret: 3, midi: 43, outcome: .correct, seconds: 1, points: 900)
        var old = BoardResult(tuning: tuning, stage: 0, input: .mouse, attempts: [a, a, a])
        old.date = Date(timeIntervalSince1970: 0)
        let miss = BoardAttempt(string: 6, fret: 3, midi: 43, outcome: .wrong, seconds: 1, points: 0)
        let new = BoardResult(tuning: tuning, stage: 0, input: .mouse, attempts: [miss, a])
        #expect(BoardMastery.boxes([old], tuning: tuning)[3] == 3)
        #expect(BoardMastery.boxes([new, old], tuning: tuning)[3] == 1)
    }

    @Test func staffPositionsForGuitarAndBass() {
        #expect(StaffMath.step(midi: 40, flat: false, bass: false) == -7) // Low E: three ledger lines below.
        #expect(StaffMath.ledgers(midi: 40, bass: false) == 3)
        #expect(StaffMath.step(midi: 52, flat: false, bass: false) == 0)  // E3 sounds, E4 written: bottom line.
        #expect(StaffMath.step(midi: 64, flat: false, bass: false) == 7)  // High E: top space.
        #expect(StaffMath.step(midi: 28, flat: false, bass: true) == -2)  // Bass low E: one ledger below.
        #expect(StaffMath.step(midi: 49, flat: true, bass: false) - StaffMath.step(midi: 49, flat: false, bass: false) == 1) // D♭ over C♯.
    }

    @Test func sprintEndsWithoutCountingTheOpenPrompt() {
        var r = BoardRound(tuning: tuning, setup: setup(.notes, length: 0), boxes: [:], flats: false, seed: 8)
        r.next(at: 0)
        _ = r.respond(position: r.answers[0], at: 1)
        r.next(at: 2)
        r.end()
        #expect(r.complete && r.result.attempts.count == 1 && r.prompt == nil)
    }

    @Test func dayStreakCountsBackFromToday() {
        let cal = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func on(_ daysAgo: Int) -> BoardResult {
            var r = BoardResult(tuning: tuning, stage: 0, input: .mouse)
            r.date = cal.date(byAdding: .day, value: -daysAgo, to: now)!
            return r
        }
        #expect(BoardResult.dayStreak([on(0), on(1), on(2), on(4)], now: now, calendar: cal) == 3)
        #expect(BoardResult.dayStreak([on(1), on(2)], now: now, calendar: cal) == 2)
        #expect(BoardResult.dayStreak([on(3)], now: now, calendar: cal) == 0)
    }

    @Test func heatColoursStepInLightness() {
        let l = FretboardStyle.heat.map { $0.light.luminance }
        #expect(Set(l).count == 6)
    }
}
