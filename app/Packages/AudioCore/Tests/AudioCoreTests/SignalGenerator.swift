import Foundation

struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum SignalGenerator {
    static let sampleRate = 48000.0

    static func sine(_ f: Double, count: Int, phase: Double = 0.3) -> [Float] {
        (0..<count).map { Float(sin(2 * .pi * f * Double($0) / sampleRate + phase)) }
    }

    /// Additive sawtooth with every harmonic strictly below Nyquist.
    static func sawtooth(_ f: Double, count: Int) -> [Float] {
        let h = Int((sampleRate / 2 - 1) / f)
        var out = [Float](repeating: 0, count: count)
        for k in 1...max(1, h) {
            let w = 2 * Double.pi * f * Double(k) / sampleRate, a = 1 / Double(k)
            for i in 0..<count { out[i] += Float(a * sin(w * Double(i) + 0.2 * Double(k))) }
        }
        return out
    }

    /// Adds white Gaussian noise at `db` (relative to the signal RMS).
    static func addNoise(_ s: [Float], db: Double, seed: UInt64 = 1) -> [Float] {
        var rng = SplitMix64(state: seed)
        let rms = sqrt(s.reduce(0.0) { $0 + Double($1 * $1) } / Double(s.count))
        let sigma = rms * pow(10, db / 20)
        return s.map { v in
            let u1 = max(Double.leastNormalMagnitude, Double.random(in: 0..<1, using: &rng))
            let u2 = Double.random(in: 0..<1, using: &rng)
            return v + Float(sigma * sqrt(-2 * log(u1)) * cos(2 * .pi * u2))
        }
    }

    /// Phase delay (samples) of a first-order allpass (a + z^-1)/(1 + a z^-1) at angular frequency w.
    private static func allpassDelay(_ a: Double, _ w: Double) -> Double {
        let num = atan2(-sin(w), a + cos(w)) - atan2(-a * sin(w), 1 + a * cos(w))
        var d = -num / w
        if d < 0 { d += 2 * .pi / w }
        return d
    }

    /// Karplus-Strong style pluck: harmonic-rich initial state (weak fundamental, strong 2nd harmonic),
    /// averaging loop filter, a dispersion allpass for slight inharmonicity, and a Thiran allpass tuned
    /// numerically so the loop's phase delay at f0 is exactly one period.
    static func pluck(_ f0: Double, seconds: Double, decay: Double = 1.5, fundamentalGain: Float = 0.35) -> [Float] {
        let count = Int(seconds * sampleRate)
        let period = sampleRate / f0
        let w0 = 2 * Double.pi / period
        let dispersion = -0.08
        let fixed = 0.5 + allpassDelay(dispersion, w0)       // lowpass + dispersion phase delay
        let loopDelay = period - fixed                         // needed delay from integer line + Thiran
        let d = Int(loopDelay) - 1                             // integer part, leaving 1...2 samples for Thiran
        var lo = -0.9, hi = 0.9                                // solve a such that D + delay(a) = loopDelay
        for _ in 0..<80 {
            let mid = 0.5 * (lo + hi)
            if Double(d) + allpassDelay(mid, w0) > loopDelay { lo = mid } else { hi = mid }
        }
        let a = 0.5 * (lo + hi)
        var line = [Float](repeating: 0, count: d)
        var rng = SplitMix64(state: 7)
        let amps: [Float] = [fundamentalGain, 1, 0.6, 0.35, 0.2, 0.12, 0.07, 0.04]
        for i in 0..<d {
            var v: Float = 0
            for (k, amp) in amps.enumerated() {
                v += amp * Float(sin(2 * .pi * Double(k + 1) * Double(i) / period))
            }
            line[i] = v + 0.08 * Float(Double.random(in: -1...1, using: &rng))
        }
        let gain = Float(exp(-period / sampleRate / decay))
        var out = [Float](repeating: 0, count: count)
        var lpPrev: Float = 0, apX: Float = 0, apY: Float = 0, dsX: Float = 0, dsY: Float = 0
        let af = Float(a), ad = Float(dispersion)
        var pos = 0
        for n in 0..<count {
            let y = line[pos]
            out[n] = y
            let lp = 0.5 * (y + lpPrev); lpPrev = y
            let ds = ad * lp + dsX - ad * dsY; dsX = lp; dsY = ds
            let ap = af * ds + apX - af * apY; apX = ds; apY = ap
            line[pos] = gain * ap
            pos = (pos + 1) % d
        }
        let peak = out.map { abs($0) }.max() ?? 1
        return out.map { $0 / peak * 0.5 }
    }
}
