import Foundation
import Testing
@testable import AudioCore

private let rate = 48000.0

private func renderAll(_ s: ToneSynth, frames: Int, block: Int = 512) -> [Float] {
    var out = [Float](repeating: 0, count: frames)
    var done = 0
    out.withUnsafeMutableBufferPointer { p in
        while done < frames {
            let n = min(block, frames - done)
            s.render(p.baseAddress! + done, frames: n)
            done += n
        }
    }
    return out
}

private func measure(_ samples: [Float], from: Int, count: Int) -> Double? {
    let det = MPMPitchDetector()
    return Array(samples[from..<(from + count)]).withUnsafeBufferPointer { det.detect($0, sampleRate: rate)?.frequency }
}

private func cents(_ f: Double, _ t: Double) -> Double { 1200 * log2(f / t) }

@Suite struct ToneSynthTests {
    @Test(arguments: [82.41, 110.0, 146.83, 196.0, 246.94, 329.63, 440.0, 880.0])
    func sineFrequency(_ f: Double) throws {
        let s = ToneSynth(sampleRate: rate)
        s.trigger(frequency: f, kind: .sine)
        let out = renderAll(s, frames: 48000)
        let m = try #require(measure(out, from: 12000, count: 8192))
        #expect(abs(cents(m, f)) < 1.0, "sine \(f): \(m)")
    }

    @Test(arguments: [82.41, 110.0, 146.83, 196.0, 246.94, 329.63, 440.0, 880.0])
    func pluckFrequency(_ f: Double) throws {
        let s = ToneSynth(sampleRate: rate)
        s.trigger(frequency: f, kind: .pluck)
        let out = renderAll(s, frames: 48000)
        let m = try #require(measure(out, from: 9600, count: 8192))
        #expect(abs(cents(m, f)) < 1.0, "pluck \(f): \(m)")
    }

    @Test func endsAfterDurationAndStaysBounded() {
        let s = ToneSynth(sampleRate: rate)
        s.trigger(frequency: 220, kind: .pluck)
        let out = renderAll(s, frames: Int(3.0 * rate), block: 333)
        #expect(out.allSatisfy { $0.isFinite && abs($0) <= 1 })
        #expect(!s.isActive)
        #expect(out[Int(2.6 * rate)...].allSatisfy { $0 == 0 })
        #expect(out[Int(0.2 * rate)..<Int(0.4 * rate)].contains { abs($0) > 0.05 })
    }

    @Test func retriggerIsClickFreeAndRetunes() throws {
        for kind in [ToneSynth.Kind.sine, .pluck] {
            let s = ToneSynth(sampleRate: rate)
            s.trigger(frequency: 110, kind: kind)
            var out = renderAll(s, frames: 20000)
            for _ in 0..<5 { s.trigger(frequency: 110, kind: kind); out += renderAll(s, frames: 77) }
            s.trigger(frequency: 330, kind: kind)
            out += renderAll(s, frames: 40000)
            #expect(out.allSatisfy { $0.isFinite && abs($0) <= 1 })
            // No click: sine moves < 0.1/sample; a pluck is bounded by its +/-0.8 noise excitation (jump <= 1.6).
            let maxJump = zip(out, out.dropFirst()).map { abs($1 - $0) }.max() ?? 0
            #expect(maxJump < (kind == .sine ? 0.35 : 1.6), "\(kind) max jump \(maxJump)")
            let m = try #require(measure(out, from: out.count - 12000, count: 8192))
            #expect(abs(cents(m, 330)) < 1.0, "\(kind) retuned: \(m)")
        }
    }

    @Test func releaseFadesToSilence() {
        let s = ToneSynth(sampleRate: rate)
        s.trigger(frequency: 220, kind: .sine)
        _ = renderAll(s, frames: 24000)
        s.release()
        let out = renderAll(s, frames: 4800)
        #expect(!s.isActive)
        #expect(out[Int(0.05 * rate)...].allSatisfy { $0 == 0 })
    }
}

@Suite struct AnalysisMuteGateTests {
    @Test func mutesWhilePlayingAndForDelayAfter() {
        var g = AnalysisMuteGate(resumeDelay: 0.15)
        #expect(!g.isMuted(now: 0))
        g.toneStarted()
        #expect(g.isMuted(now: 100))
        g.toneEnded(now: 102)
        #expect(g.isMuted(now: 102.1))
        #expect(!g.isMuted(now: 102.151))
    }

    @Test func retriggerWhilePlayingKeepsMute() {
        var g = AnalysisMuteGate()
        g.toneStarted(); g.toneStarted()
        #expect(g.isMuted(now: 5))
        g.toneEnded(now: 5)
        #expect(!g.isMuted(now: 5.2))
    }
}
