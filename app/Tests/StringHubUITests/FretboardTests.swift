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
