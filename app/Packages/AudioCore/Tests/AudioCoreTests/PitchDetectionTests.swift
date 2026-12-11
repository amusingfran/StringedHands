import AVFoundation
import Foundation
import Testing
@testable import AudioCore

private let sr = SignalGenerator.sampleRate

private func cents(_ f: Double, _ truth: Double) -> Double { 1200 * log2(f / truth) }

private struct Case { let name: String; let freq: Double }

private func testFrequencies() -> [Case] {
    var out: [Case] = (0..<25).map { i in
        let f = 30 * pow(1500.0 / 30.0, Double(i) / 24.0)
        return Case(name: String(format: "%.2f Hz", f), freq: f)
    }
    let strings: [(String, Int)] = [("B0", 23), ("E1", 28), ("B1", 35), ("E2", 40), ("A2", 45),
                                    ("D3", 50), ("G3", 55), ("B3", 59), ("E4", 64)]
    for (n, midi) in strings { out.append(Case(name: n, freq: NoteMapper.frequency(midi: midi))) }
    return out
}

private func analysisWindow(for f: Double) -> Int { f < 50 ? 8192 : 4096 }

private func runSweep(_ detector: PitchDetector) -> (worst: Double, worstName: String, octaveErrors: [String]) {
    var worst = 0.0, worstName = "", octave: [String] = []
    for c in testFrequencies() {
        for kind in ["sine", "saw"] {
            let n = analysisWindow(for: c.freq)
            let clean = kind == "sine" ? SignalGenerator.sine(c.freq, count: n) : SignalGenerator.sawtooth(c.freq, count: n)
            let sig = SignalGenerator.addNoise(clean, db: -40, seed: UInt64(c.freq * 1000))
            let est = sig.withUnsafeBufferPointer { detector.detect($0, sampleRate: sr) }
            guard let est else { octave.append("\(kind) \(c.name): nil"); continue }
            let e = cents(est.frequency, c.freq)
            if abs(e) > 300 { octave.append("\(kind) \(c.name): \(est.frequency) Hz"); continue }
            if abs(e) > abs(worst) { worst = e; worstName = "\(kind) \(c.name)" }
        }
    }
    return (worst, worstName, octave)
}

@Test func mpmSweepAccuracy() {
    let r = runSweep(MPMPitchDetector())
    print("MPM worst error: \(r.worst) cents at \(r.worstName); octave errors: \(r.octaveErrors)")
    #expect(r.octaveErrors.isEmpty)
    #expect(abs(r.worst) <= 0.5)
}

@Test func yinSweepNoOctaveErrors() {
    let r = runSweep(YINPitchDetector())
    print("YIN worst error: \(r.worst) cents at \(r.worstName); octave errors: \(r.octaveErrors)")
    #expect(r.octaveErrors.isEmpty)
}

private let pluckCases: [(String, Int, Double)] = [
    ("B0", 23, 0), ("E1", 28, 0), ("E2", 40, 0), ("A2", 45, 0), ("D3", 50, 0),
    ("G3", 55, 0), ("B3", 59, 0), ("E4", 64, 0),
]

@Test func pluckedStringProxyAccuracy() {
    let mpm = MPMPitchDetector()
    var worst = 0.0
    for (name, midi, _) in pluckCases {
        let f = NoteMapper.frequency(midi: midi)
        let n = analysisWindow(for: f)
        let note = SignalGenerator.pluck(f, seconds: 1.0)
        // Several analysis positions along the sustain.
        for start in [4000, 12000, 24000] {
            let seg = Array(note[start..<(start + n)])
            let est = seg.withUnsafeBufferPointer { mpm.detect($0, sampleRate: sr) }
            #expect(est != nil, "\(name) no pitch")
            guard let est else { continue }
            let e = cents(est.frequency, f)
            if abs(e) > abs(worst) { worst = e }
            #expect(abs(e) <= 1.0, "\(name) @\(start): \(e) cents")
        }
    }
    print("Plucked proxy worst error: \(worst) cents")
}

@Test func trackerResponseTime() {
    let cases: [(String, Int, Double)] = [("E2", 40, 150), ("A2", 45, 150), ("E4", 64, 150), ("B0", 23, 250)]
    for (name, midi, limitMs) in cases {
        let f = NoteMapper.frequency(midi: midi)
        let tracker = PitchTracker(sampleRate: sr, lowestTargetFrequency: f < 50 ? 30 : 70)
        let onset = 24000
        var signal = [Float](repeating: 0, count: onset)
        signal += SignalGenerator.pluck(f, seconds: 1.5)
        let hop = 512
        var fed = 0
        var responseMs: Double?
        var errCents = 0.0
        signal.withUnsafeBufferPointer { buf in
            while fed + hop <= buf.count {
                let r = tracker.process(UnsafeBufferPointer(rebasing: buf[fed..<(fed + hop)]))
                fed += hop
                if let r, r.isStable, fed > onset {
                    responseMs = Double(fed - onset) / sr * 1000
                    errCents = cents(r.frequency, f)
                    break
                }
            }
        }
        print("Response \(name): \(responseMs.map { String(format: "%.1f ms", $0) } ?? "none"), error \(errCents) cents")
        #expect(responseMs != nil)
        if let ms = responseMs { #expect(ms < limitMs, "\(name) \(ms) ms") }
        #expect(abs(errCents) <= 1.0)
    }
}

@Test func mpmPerformance() {
    let mpm = MPMPitchDetector()
    let sig = SignalGenerator.addNoise(SignalGenerator.sawtooth(196, count: 4096), db: -40)
    let t0 = DispatchTime.now().uptimeNanoseconds
    var sink = 0.0
    sig.withUnsafeBufferPointer { b in
        for _ in 0..<1000 { sink += mpm.detect(b, sampleRate: sr)?.frequency ?? 0 }
    }
    let us = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1000 / 1000
    print("MPM 4096: \(us) µs per call (sink \(sink > 0))")
    #expect(us < 2000)
}

/// Loads real recordings from Fixtures/ (guitar_E2.wav, bass_B0.wav, ...) when present.
@Test func realRecordingFixtures() throws {
    let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
    let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension.lowercased() == "wav" }
    guard !files.isEmpty else { print("No WAV fixtures found; skipping."); return }
    let names = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
    let mpm = MPMPitchDetector()
    for url in files {
        let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_")
        guard let note = parts.last, note.count >= 2, let base = names[String(note.first!)],
              let oct = Int(note.last!.description) else { continue }
        let accidental = note.contains("#") ? 1 : 0
        let f = NoteMapper.frequency(midi: 12 * (oct + 1) + base + accidental)
        let file = try AVAudioFile(forReading: url)
        let frames = AVAudioFrameCount(file.length)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        try file.read(into: buffer)
        let data = try #require(buffer.floatChannelData)[0]
        let n = f < 50 ? 8192 : 4096
        // Analyse after the attack: start 150 ms in.
        let start = Int(0.15 * file.processingFormat.sampleRate)
        guard Int(buffer.frameLength) >= start + n else { continue }
        let est = mpm.detect(UnsafeBufferPointer(start: data + start, count: n), sampleRate: file.processingFormat.sampleRate)
        let e = est.map { cents($0.frequency, f) }
        print("Fixture \(url.lastPathComponent): \(e.map { String(format: "%.2f cents", $0) } ?? "no pitch")")
        #expect(e != nil && abs(e!) < 50, "octave/pitch error in \(url.lastPathComponent)")
    }
}

/// The G string with other open strings ringing along (and some 60 Hz hum) used to read as the
/// detector's floor, 57.7 Hz in standard tuning: the NSDF's last lobe, cut off by the search limit
/// while still rising, counted as a peak. Seeded mixes; before the fix about 1 in 90 failed.
@Test func openStringMixesNeverReadAsTheFloor() {
    let n = 4096
    let floor = 82.41 * 0.7
    let det = MPMPitchDetector(minFrequency: floor)
    var rng = SplitMix64(state: 2026)
    let strings = [40, 45, 50, 55, 59, 64].map { NoteMapper.frequency(midi: $0) }
    var floorReads = 0
    for trial in 0..<600 {
        var sig = [Float](repeating: 0, count: n)
        for (i, f) in strings.enumerated() {
            let a: Float = i == 3 ? .random(in: 0.02...0.3, using: &rng) : (Bool.random(using: &rng) ? .random(in: 0...0.3, using: &rng) : 0)
            guard a > 0 else { continue }
            let s = Bool.random(using: &rng) ? SignalGenerator.sawtooth(f, count: n)
                : SignalGenerator.sine(f, count: n, phase: .random(in: 0...6, using: &rng))
            for k in 0..<n { sig[k] += a * s[k] }
        }
        let hum = Float.random(in: 0...0.2, using: &rng)
        for k in 0..<n { sig[k] += hum * Float(sin(2 * .pi * 60 * Double(k) / sr)) }
        sig = SignalGenerator.addNoise(sig, db: -45, seed: UInt64(trial + 1))
        if let e = sig.withUnsafeBufferPointer({ det.detect($0, sampleRate: sr) }), abs(e.frequency - floor) < 0.5 {
            floorReads += 1
        }
    }
    #expect(floorReads == 0)
}
