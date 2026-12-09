import Accelerate
import Foundation

/// YIN detector (cumulative mean normalised difference), used mainly for comparison with MPM.
/// One instance belongs to one analysis queue.
public final class YINPitchDetector: PitchDetector, @unchecked Sendable {
    public var threshold: Float
    public var minFrequency: Double
    public var maxFrequency: Double

    private let d: UnsafeMutablePointer<Float>
    private let prefix: UnsafeMutablePointer<Double>

    public init(threshold: Float = 0.1, minFrequency: Double = 20, maxFrequency: Double = 4500) {
        self.threshold = threshold
        self.minFrequency = minFrequency
        self.maxFrequency = maxFrequency
        d = .allocate(capacity: MPMPitchDetector.maxWindow / 2 + 2)
        prefix = .allocate(capacity: MPMPitchDetector.maxWindow + 1)
    }

    deinit { d.deallocate(); prefix.deallocate() }

    public func detect(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) -> PitchEstimate? {
        let n = min(samples.count, MPMPitchDetector.maxWindow)
        guard n >= 64, let x = samples.baseAddress else { return nil }
        let w = n / 2
        prefix[0] = 0
        for i in 0..<n { prefix[i + 1] = prefix[i] + Double(x[i]) * Double(x[i]) }
        guard prefix[n] > 1e-12 else { return nil }
        let maxTau = min(w, Int(sampleRate / minFrequency))
        let minTau = max(2, Int(sampleRate / maxFrequency))
        guard maxTau > minTau + 2 else { return nil }

        let e0 = prefix[w]
        d[0] = 0
        var running: Double = 0
        var tau = 1
        var found = -1
        var globalMin = -1
        var globalMinVal = Float.greatestFiniteMagnitude
        // d'(τ) is stored in place of d(τ).
        while tau <= maxTau {
            var c: Float = 0
            vDSP_dotpr(x, 1, x + tau, 1, &c, vDSP_Length(w))
            let dt = e0 + (prefix[tau + w] - prefix[tau]) - 2 * Double(c)
            running += max(0, dt)
            let cm = running > 0 ? Float(max(0, dt) * Double(tau) / running) : 1
            d[tau] = cm
            if tau >= minTau {
                if cm < globalMinVal { globalMinVal = cm; globalMin = tau }
                if found < 0 && cm < threshold && tau > 2 {
                    found = tau
                    // Walk down to the local minimum.
                    while found + 1 <= maxTau {
                        let nt = found + 1
                        var c2: Float = 0
                        vDSP_dotpr(x, 1, x + nt, 1, &c2, vDSP_Length(w))
                        let d2 = e0 + (prefix[nt + w] - prefix[nt]) - 2 * Double(c2)
                        running += max(0, d2)
                        d[nt] = running > 0 ? Float(max(0, d2) * Double(nt) / running) : 1
                        if d[nt] < d[found] { found = nt } else { break }
                    }
                    break
                }
            }
            tau += 1
        }
        let t = found > 0 ? found : globalMin
        guard t > 1, t < maxTau else { return nil }
        let (delta, _) = parabolic(-d[t - 1], -d[t], -d[t + 1])
        let period = Double(t) + Double(delta)
        let clarity = max(0, min(1, 1 - d[t]))
        return PitchEstimate(frequency: sampleRate / period, clarity: clarity)
    }
}
