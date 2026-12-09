import Testing
@testable import AudioCore

@Suite struct NoteMapperTests {
    @Test func a440IsA4() throws {
        let r = try #require(NoteMapper.reading(frequency: 440))
        #expect(r.midi == 69 && r.octave == 4 && r.noteIndex == 9)
        #expect(abs(r.cents) < 0.001)
    }

    @Test func lowE() throws {
        let r = try #require(NoteMapper.reading(frequency: 82.41))
        #expect(NoteMapper.name(noteIndex: r.noteIndex) == "E")
        #expect(r.octave == 2)
        #expect(abs(r.cents) < 1)
    }

    @Test func lowB() throws {
        let r = try #require(NoteMapper.reading(frequency: 30.87))
        #expect(NoteMapper.name(noteIndex: r.noteIndex) == "B")
        #expect(r.octave == 0)
    }

    @Test func referenceShift() throws {
        let r = try #require(NoteMapper.reading(frequency: 440, a4: 442))
        #expect(r.midi == 69)
        #expect(r.cents < -7 && r.cents > -9)
        let same = try #require(NoteMapper.reading(frequency: 442, a4: 442))
        #expect(abs(same.cents) < 0.001)
    }

    @Test func centsSign() throws {
        #expect(try #require(NoteMapper.reading(frequency: 445)).cents > 0)
        #expect(try #require(NoteMapper.reading(frequency: 435)).cents < 0)
    }

    @Test func names() {
        #expect(NoteMapper.name(noteIndex: 0, naming: .latin) == "Do")
        #expect(NoteMapper.name(noteIndex: 0, naming: .anglo) == "C")
        #expect(abs(NoteMapper.frequency(midi: 69) - 440) < 1e-9)
    }
}
