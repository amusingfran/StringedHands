import Foundation
import Synchronization

/// Reference-tone generator (sine or Karplus-Strong pluck). `render` is realtime-safe: no allocation, no locks.
/// Parameters travel through atomics; `trigger`/`release` may be called from any thread.
final class ToneSynth: @unchecked Sendable {
    enum Kind: Int, Sendable { case sine, pluck }

    static let duration = 2.5
    private static let maxDelay = 16384

    let sampleRate: Double
    // Lock-free parameters (written by control thread, read by render).
    private let freqBits = Atomic<UInt64>(0)
    private let kindRaw = Atomic<Int>(0)
    private let triggerGen = Atomic<Int>(0)
    private let releaseGen = Atomic<Int>(0)
    private let activeFlag = Atomic<Bool>(false)

    // Render-thread state.
    private let delay: UnsafeMutablePointer<Float>
    private var seenTrigger = 0, seenRelease = 0
    private var active = false
    private var pending = false
    private var ramping = false
    private var rampGain: Float = 1
    private var rampStep: Float = 0
    private var pos = 0
    private let total: Int
    private var kind = Kind.sine
    private var phase = 0.0, phaseInc = 0.0
    private var delayLen = 1, idx = 0
    private var lpPrev: Float = 0
    private var apC: Float = 0, apX1: Float = 0, apY1: Float = 0
    private var rng: UInt64 = 0x2545_F491_4F6C_DD1D

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        total = Int(Self.duration * sampleRate)
        delay = .allocate(capacity: Self.maxDelay)
        delay.initialize(repeating: 0, count: Self.maxDelay)
    }
    deinit { delay.deallocate() }

    var isActive: Bool { activeFlag.load(ordering: .acquiring) }

    func trigger(frequency: Double, kind: Kind) {
        freqBits.store(frequency.bitPattern, ordering: .relaxed)
        kindRaw.store(kind.rawValue, ordering: .relaxed)
        triggerGen.add(1, ordering: .releasing)
    }

    func release() { releaseGen.add(1, ordering: .releasing) }

    /// Allpass coefficient whose phase delay at `omega` equals `tau` samples (bisection; init-time cost only).
    static func allpassCoefficient(omega: Double, tau: Double) -> Double {
        func delayFor(_ c: Double) -> Double {
            let num = atan2(-sin(omega), c + cos(omega))
            let den = atan2(-c * sin(omega), 1 + c * cos(omega))
            var phi = num - den
            if phi > 0 { phi -= 2 * .pi }
            return -phi / omega
        }
        var lo = -0.95, hi = 0.95   // delay decreases as C increases
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if delayFor(mid) > tau { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }

    private func nextNoise() -> Float {
        rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
        return Float(Int64(bitPattern: rng) >> 40) / Float(1 << 23)
    }

    private func startVoice() {
        let f = min(max(Double(bitPattern: freqBits.load(ordering: .relaxed)), 20), sampleRate * 0.4)
        kind = Kind(rawValue: kindRaw.load(ordering: .relaxed)) ?? .sine
        pos = 0; ramping = false; rampGain = 1; active = true
        activeFlag.store(true, ordering: .releasing)
        phase = 0; phaseInc = 2 * .pi * f / sampleRate
        guard kind == .pluck else { return }
        let n = sampleRate / f
        // Loop delay = L (buffer) + 0.5 (two-point average) + allpass fractional part in [0.5, 1.5).
        delayLen = max(2, min(Self.maxDelay, Int(n - 1)))
        let tau = n - 0.5 - Double(delayLen)
        apC = Float(Self.allpassCoefficient(omega: phaseInc, tau: tau))
        apX1 = 0; apY1 = 0; lpPrev = 0; idx = 0
        var mean: Float = 0
        for i in 0..<delayLen { let v = nextNoise(); delay[i] = v; mean += v }
        mean /= Float(delayLen)
        for i in 0..<delayLen { delay[i] -= mean }
    }

    func render(_ out: UnsafeMutablePointer<Float>, frames: Int) {
        let tg = triggerGen.load(ordering: .acquiring)
        if tg != seenTrigger {
            seenTrigger = tg
            pending = true
            if !active { pending = false; startVoice() } else { ramping = true; rampStep = Float(1 / (0.008 * sampleRate)) }
        }
        let rg = releaseGen.load(ordering: .acquiring)
        if rg != seenRelease {
            seenRelease = rg
            if active { pending = false; ramping = true; rampStep = Float(1 / (0.03 * sampleRate)) }
        }
        let fadeIn = Int((kind == .pluck ? 0.004 : 0.03) * sampleRate)
        let fadeOut = Int(0.3 * sampleRate)
        for i in 0..<frames {
            guard active else { out[i] = 0; continue }
            var s: Float
            if kind == .sine {
                s = Float(sin(phase)) * 0.4
                phase += phaseInc
                if phase > 2 * .pi { phase -= 2 * .pi }
            } else {
                let x = delay[idx]
                let lp = 0.5 * (x + lpPrev)
                lpPrev = x
                let ap = apC * lp + apX1 - apC * apY1
                apX1 = lp; apY1 = ap
                delay[idx] = ap * 0.9985
                idx += 1; if idx >= delayLen { idx = 0 }
                s = x * 0.8
            }
            var env: Float = 1
            if pos < fadeIn { env = Float(pos) / Float(fadeIn) }
            let remaining = total - pos
            if remaining < fadeOut { env = min(env, Float(remaining) / Float(fadeOut)) }
            s *= env
            if ramping {
                rampGain -= rampStep
                if rampGain <= 0 {
                    s = 0
                    if pending { pending = false; startVoice() } else { active = false; ramping = false; activeFlag.store(false, ordering: .releasing) }
                    out[i] = 0
                    continue
                }
                s *= rampGain
            }
            pos += 1
            if pos >= total { active = false; activeFlag.store(false, ordering: .releasing) }
            out[i] = max(-1, min(1, s))
        }
    }
}

/// Pure mute-window logic: pitch readings are ignored while the reference tone sounds, and for `resumeDelay` after.
public struct AnalysisMuteGate: Sendable {
    public var resumeDelay: TimeInterval
    private var playing = false
    private var until: TimeInterval = 0

    public init(resumeDelay: TimeInterval = 0.15) { self.resumeDelay = resumeDelay }

    public mutating func toneStarted() { playing = true }
    public mutating func toneEnded(now: TimeInterval) { playing = false; until = now + resumeDelay }
    public func isMuted(now: TimeInterval) -> Bool { playing || now < until }
}
