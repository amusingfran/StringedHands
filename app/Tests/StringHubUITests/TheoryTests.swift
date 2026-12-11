import Testing
@testable import StringHubUI

@Suite struct TheoryTests {
    let standard = [40, 45, 50, 55, 59, 64]

    @Test func spellsByLetter() {
        #expect(Theory.spell(3, letter: 2) == "E♭")   // C minor third
        #expect(Theory.spell(6, letter: 3) == "F♯")   // D major third
        #expect(Theory.spell(5, letter: 2) == "E♯")   // C♯ major third
        #expect(Theory.spell(0, letter: 1) == "D𝄫")
    }

    @Test func degreeLabels() {
        let m7b5 = ChordQuality.all.first { $0.id == "m7b5" }!
        #expect(m7b5.formula.map(\.label) == ["R", "♭3", "♭5", "♭7"])
        let dim7 = ChordQuality.all.first { $0.id == "dim7" }!
        #expect(dim7.formula.map(\.semitones) == [0, 3, 6, 9])
    }

    @Test func openChordsAreFound() {
        func has(_ root: Int, _ q: String, _ shape: [Int?]) -> Bool {
            let quality = ChordQuality.all.first { $0.id == q }!
            return VoicingFinder.voicings(root: root, quality: quality, tuning: standard).contains { $0.frets == shape }
        }
        #expect(has(0, "maj", [nil, 3, 2, 0, 1, 0]))   // open C
        #expect(has(7, "maj", [3, 2, 0, 0, 0, 3]))      // open G
        #expect(has(9, "min", [nil, 0, 2, 2, 1, 0]))    // open Am
        #expect(has(4, "maj", [0, 2, 2, 1, 0, 0]))      // open E
        #expect(has(5, "maj", [1, 3, 3, 2, 1, 1]))      // F barre
    }

    @Test func everyVoicingIsPlayableAndCorrect() {
        for root in 0..<12 {
            for q in ChordQuality.all {
                let vs = VoicingFinder.voicings(root: root, quality: q, tuning: standard)
                #expect(!vs.isEmpty, "no shape for \(root) \(q.id)")
                let tones = Set(q.formula.map { ($0.semitones + root) % 12 })
                for v in vs {
                    let played = v.frets.indices.compactMap { i in v.frets[i].map { (standard[i] + $0) % 12 } }
                    #expect(Set(played).isSubset(of: tones))
                    #expect(played.first == root)          // root in the bass
                    #expect(v.span <= 3)
                }
            }
        }
    }

    @Test func dropDTuningGivesItsOwnShapes() {
        let dropD = [38, 45, 50, 55, 59, 64]
        let d5 = ChordQuality.all.first { $0.id == "5" }!
        let vs = VoicingFinder.voicings(root: 2, quality: d5, tuning: dropD)
        #expect(vs.contains { $0.frets.prefix(3) == [0, 0, 0] })   // one-finger power chord, open
    }

    @Test func modesShareTheirParent() {
        #expect(Mode.major.count == 7)
        #expect(Mode.major.map(\.brightness) == [3, 2, 1, 0, -1, -2, -3])
        for m in Mode.major { #expect(m.formula.count == 7) }
    }
}
