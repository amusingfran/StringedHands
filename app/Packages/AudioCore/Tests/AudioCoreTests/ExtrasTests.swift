import Testing
import Foundation
@testable import AudioCore

private func tempURL() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "afinador-\(UUID().uuidString)").appending(path: "tunings.json")
}

private let std = Tuning.defaultTuning(for: .guitar6)
private let bass = Tuning.defaultTuning(for: .bass4)

struct SongTests {
    @Test func songStoreRoundTripAndOrder() throws {
        let url = tempURL().deletingLastPathComponent().appending(path: "songs.json")
        var s = SongStore(url: url)
        try s.save(Song(id: "a", title: "Alpha", artist: "X", tuningID: std.id))
        try s.save(Song(id: "b", title: "Beta", tuningID: "factory.guitar6.dropD", semitoneOffset: -1, centsOffset: 5, a4: 432))
        try s.save(Song(id: "c", title: "Gamma", tuningID: std.id))
        try s.move(from: IndexSet(integer: 2), to: 0)
        let r = SongStore(url: url)
        #expect(r.songs.map(\.id) == ["c", "a", "b"])
        #expect(r.songs[2].a4 == 432 && r.songs[2].semitoneOffset == -1)
        try s.delete(id: "a")
        #expect(SongStore(url: url).songs.count == 2)
        #expect(Song(title: "Hello", artist: "Zed", tuningID: "x").matches(query: "zed"))
    }

    @Test @MainActor func backupRoundTripAndMerge() throws {
        let dir = tempURL()
        let custom = Tuning(id: "custom.1", name: "Mía", instrument: .guitar6, strings: [38, 45, 50, 55, 59, 64])
        let defaultsA = UserDefaults(suiteName: "t.\(UUID().uuidString)")!
        let a = TunerEngine(defaults: defaultsA, storeURL: dir)
        try a.saveCustomTuning(custom)
        try a.saveSong(Song(id: "s1", title: "Uno", tuningID: custom.id, semitoneOffset: -2))
        a.a4 = 442
        let data = try a.makeBackup(extraPreferenceKeys: ["ui.theme"]).encoded()
        let backup = try Backup.decode(data)
        #expect(backup.customTunings == [custom] && backup.songs.count == 1)
        #expect(backup.preferences["tuner.a4"] == .number(442))

        let defaultsB = UserDefaults(suiteName: "t.\(UUID().uuidString)")!
        let b = TunerEngine(defaults: defaultsB, storeURL: tempURL())
        let first = try b.importBackup(backup)
        #expect(first.tuningsAdded == 1 && first.songsAdded == 1)
        #expect(b.a4 == 442)
        let again = try b.importBackup(backup)
        #expect(again.tuningsAdded == 0 && again.songsAdded == 0)
        #expect(b.songs.count == 1)
        #expect(throws: (any Error).self) { try Backup.decode(Data("{\"format\":\"x\"}".utf8)) }
    }

    @Test @MainActor func applySongSetsTunerAndStaysCurrentUntilChanged() throws {
        let e = TunerEngine(defaults: UserDefaults(suiteName: "t.\(UUID().uuidString)")!, storeURL: tempURL())
        let song = Song(id: "s", title: "S", tuningID: bass.id, semitoneOffset: -1, centsOffset: 3, a4: 438)
        try e.saveSong(song)
        e.apply(song: song)
        #expect(e.instrument == .bass4 && e.tuningID == bass.id && e.semitoneOffset == -1 && e.a4 == 438)
        #expect(e.currentSong?.id == "s")
        e.semitoneOffset = 0
        #expect(e.currentSong == nil)
    }
}

struct IntonationTests {
    @Test func verdictsAndSigns() {
        #expect(IntonationVerdict(cents: 2.9) == .good)
        #expect(IntonationVerdict(cents: -3) == .good)
        #expect(IntonationVerdict(cents: 8) == .sharp)
        #expect(IntonationVerdict(cents: -8) == .flat)
        #expect(IntonationVerdict.sharp.advice.contains("puente"))
        #expect(IntonationVerdict.flat.advice.contains("mástil"))
    }

    @Test func wizardFlowWithFakeStream() {
        let targets = std.frequencies()
        var c = IntonationCheck(targets: targets)
        #expect(c.step == .harmonic(string: 0))
        let h = targets[0] * 2
        let fretted = h * pow(2, 10.0 / 1200)   // +10 cents
        var t = 0.0
        // Noise frames (fundamental) are ignored.
        for _ in 0..<30 { c.feed(frequency: targets[0], now: t); t += 0.02 }
        #expect(c.step == .harmonic(string: 0))
        for _ in 0..<40 { c.feed(frequency: h, now: t); t += 0.02 }
        #expect(c.step == .fretted(string: 0))
        c.feed(frequency: nil, now: t); t += 0.02   // new pluck
        for _ in 0..<40 { c.feed(frequency: fretted, now: t); t += 0.02 }
        guard case .result(let r) = c.step else { Issue.record("no result"); return }
        #expect(abs(r.cents - 10) < 0.01 && r.verdict == .sharp)
        c.next()
        #expect(c.step == .harmonic(string: 1))
        c.retry()
        #expect(c.step == .harmonic(string: 1))
        for _ in 0..<5 { c.next() }
        #expect(c.step == .finished)
        #expect(c.results.count == 1)
    }

    @Test func unstableSignalDoesNotCapture() {
        var col = StableReadingCollector()
        var t = 0.0
        for i in 0..<60 { _ = col.feed(i % 2 == 0 ? 100 : 110, now: t); t += 0.02 }
        #expect(col.progress < 0.1)
        var got: Double?
        for _ in 0..<40 { got = col.feed(100.2, now: t) ?? got; t += 0.02 }
        #expect(got != nil && abs(got! - 100.2) < 0.01)
    }
}

struct HarmonicPairTests {
    @Test func standardGuitarPairs() {
        let p = HarmonicPairPlanner.pairs(frequencies: std.frequencies())
        #expect(p.count == 5)
        for i in [0, 1, 2, 4] { #expect(p[i].lowHarmonic == 4 && p[i].highHarmonic == 3) }
        #expect(p[0].lowFrets == [5] && p[0].highFrets == [7, 19])
        #expect(p[3].lowHarmonic == 5 && p[3].highHarmonic == 4)   // G-B
        #expect(p[3].lowFrets == [4, 9] && p[3].highFrets == [5])
        #expect(abs(p[0].expectedCents) < 3)
    }

    @Test func bassPairs() {
        let p = HarmonicPairPlanner.pairs(frequencies: bass.frequencies())
        #expect(p.count == 3)
        #expect(p.allSatisfy { $0.lowHarmonic == 4 && $0.highHarmonic == 3 })
    }

    @Test func wizardTransitionsAndVerdict() {
        let t = std.frequencies()
        var w = HarmonicPairCheck(targets: t)
        #expect(w.step == .lowHarmonic(pair: 0))
        let pair = w.pairs[0]
        let low = Double(pair.lowHarmonic) * t[0]
        // Higher string 12 cents sharp.
        let high = Double(pair.highHarmonic) * t[1] * pow(2, 12.0 / 1200)
        var now = 0.0
        for _ in 0..<40 { w.feed(frequency: low, now: now); now += 0.02 }
        #expect(w.step == .highHarmonic(pair: 0))
        w.feed(frequency: nil, now: now); now += 0.02
        for _ in 0..<40 { w.feed(frequency: high, now: now); now += 0.02 }
        guard case .result(let r) = w.step else { Issue.record("no result"); return }
        #expect(abs(r.errorCents - 12) < 0.01 && r.verdict == .highSharp)
        for _ in 0..<5 { w.next() }
        #expect(w.step == .finished)
    }

    @Test @MainActor func suspendReasonsCompose() {
        let e = TunerEngine(defaults: UserDefaults(suiteName: "t.\(UUID().uuidString)")!, storeURL: tempURL())
        e.suspend(.settings); e.suspend(.settings)
        #expect(e.isSuspended && !e.isRunning)
        e.resume(.settings)
        #expect(!e.isSuspended)
    }
}
