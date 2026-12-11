import Testing
import Foundation
@testable import AudioCore

@Suite struct TuningTests {
    @Test func factoryFrequencies() {
        let std = Tuning.defaultTuning(for: .guitar6)
        #expect(abs(std.frequencies()[0] - 82.41) < 0.01)
        let b5 = Tuning.factory.first { $0.instrument == .bass5 }!
        #expect(abs(b5.frequencies()[0] - 30.87) < 0.01)
        let f8 = Tuning.factory.first { $0.instrument == .guitar8 }!
        #expect(abs(f8.frequencies()[0] - 46.25) < 0.01)
        #expect(Set(Tuning.factory.map(\.instrument)) == Set(Instrument.allCases))
        for t in Tuning.factory { #expect(t.strings.count == t.instrument.stringCount) }
    }

    @Test func transposition() {
        var s = TunerSession()
        s.semitoneOffset = -1
        s.update(frequency: NoteMapper.frequency(midi: 39), now: 0)
        #expect(s.noteIndex == 3 && s.octave == 2) // Eb2
        #expect(s.detectedString == 0)
        #expect(abs(s.targetFrequencies[0] - 77.78) < 0.01)
        s.semitoneOffset = 0; s.centsOffset = 50
        #expect(abs(1200 * log2(s.targetFrequencies[0] / 82.41) - 50) < 0.1)
    }

    @Test func autoIgnoresReadingsFarFromEveryString() {
        var s = TunerSession()
        s.mode = .preset
        let g3 = NoteMapper.frequency(midi: 55)
        s.update(frequency: g3 * 1.003, now: 0)
        #expect(s.detectedString == 3)
        // A glitch at the detector floor (57.7 Hz) keeps the G reading instead of showing E at −617.
        s.update(frequency: 57.7, now: 0.05)
        #expect(s.detectedString == 3 && abs((s.cents ?? 99) - 5.2) < 1)
        // Past the hold time it clears instead.
        s.update(frequency: 57.7, now: 5)
        #expect(s.cents == nil)
        // A locked string still shows a far reading.
        s.lockedString = 0
        s.update(frequency: 57.7, now: 6)
        #expect(s.detectedString == 0 && (s.cents ?? 0) < -600)
    }

    @Test func perStringOffsets() {
        var s = TunerSession()
        s.stringOffsets = [0, 2, 0, 0, 0, -1]
        let t = s.targetFrequencies
        #expect(abs(t[0] - 82.41) < 0.01)
        #expect(abs(t[1] - NoteMapper.frequency(midi: 47)) < 0.001) // A2 + whole tone = B2
        #expect(abs(t[5] - NoteMapper.frequency(midi: 63)) < 0.001) // E4 - semitone = Eb4
        s.update(frequency: NoteMapper.frequency(midi: 47), now: 0)
        #expect(s.detectedString == 1 && s.noteIndex == 11 && s.octave == 2 && abs(s.cents ?? 9) < 0.01)
        // Short/empty arrays are tolerated.
        s.stringOffsets = [1]
        #expect(abs(s.targetFrequencies[0] - NoteMapper.frequency(midi: 41)) < 0.001)
        #expect(abs(s.targetFrequencies[1] - 110) < 0.01)
    }

    @MainActor @Test func engineStringOffsetsResetOnTuningChange() {
        let d = UserDefaults(suiteName: "test.stringoffsets.\(UUID().uuidString)")!
        let e = TunerEngine(defaults: d, storeURL: FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/t.json"))
        e.transposeString(0, by: 1); e.transposeString(0, by: 1)
        #expect(e.stringOffsets[0] == 2)
        #expect(abs(e.session.targetFrequencies[0] - NoteMapper.frequency(midi: 42)) < 0.001)
        e.mode = .preset; e.toggleLock(string: 0)
        #expect(abs(e.referenceFrequency - NoteMapper.frequency(midi: 42)) < 0.001)
        e.transposeString(0, by: -2)
        #expect(e.stringOffsets.isEmpty)
        e.transposeString(1, by: 1)
        e.tuningID = Tuning.factory.first { $0.id.hasSuffix("dropD") && $0.instrument == .guitar6 }!.id
        #expect(e.stringOffsets.isEmpty && e.session.stringOffsets.isEmpty)
    }

    @Test func autoDetectNearestString() {
        var s = TunerSession()
        s.update(frequency: 112, now: 0)   // between A2 110 and D3 146.8 -> A2
        #expect(s.detectedString == 1)
        s.update(frequency: 329, now: 1)
        #expect(s.detectedString == 5)
    }

    @Test func lockMode() {
        var s = TunerSession()
        s.lockedString = 4
        s.update(frequency: 110, now: 0)
        #expect(s.detectedString == 4)
        #expect((s.cents ?? 0) < -500)
    }

    @Test func inTuneHysteresisAndDwell() {
        var s = TunerSession()
        let target = s.targetFrequencies[0]
        func f(_ cents: Double) -> Double { target * pow(2, cents / 1200) }
        s.update(frequency: f(1), now: 0)
        s.update(frequency: f(1), now: 0.2)
        #expect(!s.isInTune)
        s.update(frequency: f(1), now: 0.31)
        #expect(s.isInTune && s.doneStrings == [0])
        s.update(frequency: f(3), now: 0.4)      // inside hysteresis band: stays
        #expect(s.isInTune)
        s.update(frequency: f(5), now: 0.5)      // beyond exit: drops
        #expect(!s.isInTune)
        s.update(frequency: f(3), now: 0.6)      // 3 cents does not re-enter
        s.update(frequency: f(3), now: 1.0)
        #expect(!s.isInTune)
        s.update(frequency: f(0), now: 1.1)
        s.update(frequency: f(0), now: 1.3)
        #expect(!s.isInTune)
        s.update(frequency: f(0), now: 1.41)
        #expect(s.isInTune)
    }

    @Test func allDoneAndHold() {
        var s = TunerSession(tuning: Tuning(id: "x", name: "x", instrument: .bass4, strings: [28, 33]))
        for (i, t) in s.targetFrequencies.enumerated() {
            s.update(frequency: t, now: Double(i) * 10)
            s.update(frequency: t, now: Double(i) * 10 + 0.4)
        }
        #expect(s.allDone)
        s.update(frequency: nil, now: 100)
        s.update(frequency: nil, now: 100.2)
        #expect(s.frequency == nil)
    }

    @Test func chromaticWithA4References() {
        var s = TunerSession()
        s.mode = .chromatic; s.a4 = 432
        s.update(frequency: 432, now: 0)
        #expect(s.noteIndex == 9 && s.octave == 4 && abs(s.cents!) < 0.01)
        s.a4 = 442
        s.update(frequency: 442, now: 1)
        #expect(s.noteIndex == 9 && abs(s.cents!) < 0.01)
        s.update(frequency: 440, now: 2)
        #expect(abs(s.cents! + 7.85) < 0.05)
        #expect(s.lowestTargetFrequency == 30)
    }

    @Test func lowestTargetFrequencyFollowsTuning() {
        var s = TunerSession()
        #expect(s.lowestTargetFrequency > 80)
        s.tuning = Tuning.factory.first { $0.instrument == .bass5 }!
        #expect(s.lowestTargetFrequency < 50)
        #expect(PitchTracker(sampleRate: 44100, lowestTargetFrequency: s.lowestTargetFrequency).windowSize == 8192)
    }
}

@Suite struct StoreAndRingTests {
    @Test func storeRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "tunings.json")
        var store = TuningStore(url: url)
        let t = Tuning(id: "custom.1", name: "Mía", instrument: .guitar6, strings: [38, 45, 50, 55, 59, 64])
        try store.save(t)
        #expect(throws: TuningStoreError.self) { try store.save(Tuning.factory[0]) }
        #expect(throws: TuningStoreError.self) { try store.delete(id: Tuning.factory[0].id) }
        let reloaded = TuningStore(url: url)
        #expect(reloaded.custom == [t])
        #expect(reloaded.all.count == Tuning.factory.count + 1)
        var again = reloaded
        try again.delete(id: "custom.1")
        #expect(TuningStore(url: url).custom.isEmpty)
    }

    @Test func ringWraparoundAndOverflow() {
        let ring = SPSCRingBuffer(capacity: 8)
        var out = [Float](repeating: 0, count: 8)
        var next: Float = 0
        for _ in 0..<5 {
            let src = (0..<5).map { _ in next += 1; return next }
            #expect(src.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 5) } == 5)
            let n = out.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, maxCount: 8) }
            #expect(n == 5 && out[0..<5].elementsEqual(src))
        }
        let big = [Float](repeating: 1, count: 12)
        #expect(big.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 12) } == 8)
        #expect(ring.droppedSamples == 4)
    }

    @Test func ringSPSCConcurrent() async {
        let ring = SPSCRingBuffer(capacity: 1024)
        let total = 200_000
        let producer = Task.detached {
            var i = 0
            var chunk = [Float](repeating: 0, count: 64)
            while i < total {
                let n = min(64, total - i)
                for k in 0..<n { chunk[k] = Float(i + k) }
                let w = chunk.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: n) }
                i += w
            }
        }
        var expected = 0
        var buf = [Float](repeating: 0, count: 256)
        var ok = true
        while expected < total {
            let n = buf.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, maxCount: 256) }
            for k in 0..<n where buf[k] != Float(expected + k) { ok = false }
            expected += n
            if !ok { break }
            if n == 0 { await Task.yield() }
        }
        await producer.value
        #expect(ok && expected == total)
    }
}
