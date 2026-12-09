import Foundation
import Testing
@testable import AudioCore

@Suite struct HumTests {
    private let sr = SignalGenerator.sampleRate
    private func cents(_ f: Double, _ truth: Double) -> Double { 1200 * log2(f / truth) }

    private func hum(count: Int, dB: Double = -55) -> [Float] {
        let a = Float(pow(10, dB / 20) * 2.0.squareRoot())
        let s60 = SignalGenerator.sine(60, count: count, phase: 0.7), s120 = SignalGenerator.sine(120, count: count, phase: 1.9)
        return (0..<count).map { a * (s60[$0] + s120[$0]) }
    }

    private func run(_ tracker: PitchTracker, _ x: [Float], hop: Int = 400, onHop: (Int, PitchReading?) -> Void) {
        var i = 0, h = 0
        while i + hop <= x.count {
            let r = x[i..<(i + hop)].withUnsafeBufferPointer { tracker.process($0) }
            onHop(i + hop, r); i += hop; h += 1
        }
    }

    @Test func decayingE2WithHumNeverFallsToMains() {
        let lead = Int(2.5 * sr)
        let note = SignalGenerator.pluck(82.41, seconds: 12, decay: 1.5)
        let h = hum(count: lead + note.count)
        var x = h
        for i in 0..<note.count { x[lead + i] += note[i] }
        let tracker = PitchTracker(sampleRate: sr, lowestTargetFrequency: 70, mainsFrequency: 60)
        let humRMS = -55.0 + 3.0 // two equal sines at -55 dBFS each
        var good = 0, hummy = 0
        run(tracker, x) { end, r in
            guard let r else { return }
            if abs(cents(r.frequency, 60)) < 100 { hummy += 1 }
            let n = end - lead
            guard n > Int(0.6 * sr), n <= note.count else { return }
            let w = note[max(0, n - 2048)..<n]
            let rms = 10 * log10(Double(w.reduce(0) { $0 + Double($1 * $1) }) / Double(w.count))
            if rms >= humRMS + 10 && r.isStable {
                #expect(abs(cents(r.frequency, 82.41)) <= 1, "E2 off by \(cents(r.frequency, 82.41)) cents")
                good += 1
            }
        }
        #expect(hummy == 0)
        #expect(good > 50)
    }

    @Test func pureHumProducesNoOutput() {
        for mains in [60.0, nil] as [Double?] {
            let tracker = PitchTracker(sampleRate: sr, lowestTargetFrequency: 70, mainsFrequency: mains)
            var outputs = 0
            run(tracker, hum(count: Int(6 * sr))) { end, r in if r != nil && end > Int(1.5 * sr) { outputs += 1 } }
            #expect(outputs == 0)
        }
    }

    /// Quiet lead-in so the auto gate learns a low floor before the note starts.
    private func withLeadIn(_ x: [Float]) -> [Float] {
        SignalGenerator.addNoise([Float](repeating: 0.001, count: Int(1.5 * sr)), db: 0) + x
    }

    @Test func b1StillDetectedWithNotch() {
        let tracker = PitchTracker(sampleRate: sr, lowestTargetFrequency: 55, mainsFrequency: 60)
        let f = 61.74
        let x = SignalGenerator.sine(f, count: Int(1.0 * sr)).map { $0 * 0.3 }
        var last: PitchReading?
        run(tracker, withLeadIn(SignalGenerator.pluck(f, seconds: 2, decay: 3))) { _, r in if let r { last = r } }
        #expect(last != nil)
        if let last { #expect(abs(cents(last.frequency, f)) <= 1, "pluck \(cents(last.frequency, f))") }
        let t2 = PitchTracker(sampleRate: sr, lowestTargetFrequency: 55, mainsFrequency: 60)
        last = nil
        run(t2, withLeadIn(x + x)) { _, r in if let r { last = r } }
        #expect(last != nil)
        if let last { #expect(abs(cents(last.frequency, f)) <= 1, "sine \(cents(last.frequency, f))") }
    }

    @Test func a1SharpStillDetectedWithNotch() {
        let f = 58.27
        let tracker = PitchTracker(sampleRate: sr, lowestTargetFrequency: 55, mainsFrequency: 60)
        var last: PitchReading?
        run(tracker, withLeadIn(SignalGenerator.pluck(f, seconds: 2, decay: 3))) { _, r in if let r { last = r } }
        #expect(last != nil)
        if let last { #expect(abs(cents(last.frequency, f)) <= 1) }
    }
}
