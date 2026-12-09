import Foundation

/// Smoothed, gated pitch output for UI consumption.
public struct PitchReading: Sendable, Equatable {
    public var frequency: Double
    public var clarity: Float
    public var rmsDB: Float
    public var isStable: Bool
}

/// Stateful tracker: feed successive hops, get readings. Pure and testable; no allocation per hop.
/// One instance belongs to one analysis queue.
public final class PitchTracker: @unchecked Sendable {
    public let sampleRate: Double
    public let windowSize: Int
    public let conditioner: SignalConditioner
    public var minClarity: Float = 0.8
    /// Time after an onset during which readings are suppressed (attack transient).
    public var onsetIgnoreSeconds: Double = 0.04
    public var onsetJumpDB: Float = 6

    private static let maxChunk = 2048
    private let detector: MPMPitchDetector
    private let window: UnsafeMutablePointer<Float>
    private let scratch: UnsafeMutablePointer<Float>
    // Fixed small state (pointers keep it allocation-free and cheap to mutate).
    private let recent: UnsafeMutablePointer<Double>    // last 5 raw frequencies (ring)
    private let sortBuf: UnsafeMutablePointer<Double>
    private let stableBuf: UnsafeMutablePointer<Double> // last 4 median outputs
    private let energy: UnsafeMutablePointer<Double>    // last 4 hop energies (newest first)
    private let energyN: UnsafeMutablePointer<Int>
    private var recentCount = 0, recentPos = 0
    private var stableCount = 0
    private var smoothed: Double?
    private var ignoreRemaining = 0
    private var sinceOnset = 0
    private var misses = 0
    private var wasOpen = false
    /// Consecutive samples of clear (clarity >= 0.95) estimates sitting on the mains hum frequencies.
    private var humCleanSamples = 0
    private static let humToleranceCents = 35.0

    public init(sampleRate: Double = 48000, lowestTargetFrequency: Double = 70, conditioner: SignalConditioner? = nil,
                mainsFrequency: Double? = nil) {
        self.sampleRate = sampleRate
        windowSize = lowestTargetFrequency < 50 ? 8192 : 4096
        self.conditioner = conditioner ?? SignalConditioner(sampleRate: sampleRate)
        self.conditioner.setMainsFrequency(mainsFrequency)
        detector = MPMPitchDetector(minFrequency: max(15, lowestTargetFrequency * 0.7))
        window = .allocate(capacity: windowSize)
        window.initialize(repeating: 0, count: windowSize)
        scratch = .allocate(capacity: Self.maxChunk)
        recent = .allocate(capacity: 5); recent.initialize(repeating: 0, count: 5)
        sortBuf = .allocate(capacity: 5); sortBuf.initialize(repeating: 0, count: 5)
        stableBuf = .allocate(capacity: 4); stableBuf.initialize(repeating: 0, count: 4)
        energy = .allocate(capacity: 4); energy.initialize(repeating: 0, count: 4)
        energyN = .allocate(capacity: 4); energyN.initialize(repeating: 0, count: 4)
    }

    deinit {
        window.deallocate(); scratch.deallocate(); recent.deallocate(); sortBuf.deallocate()
        stableBuf.deallocate(); energy.deallocate(); energyN.deallocate()
    }

    public func reset() {
        window.update(repeating: 0, count: windowSize)
        energy.update(repeating: 0, count: 4); energyN.update(repeating: 0, count: 4)
        conditioner.reset()
        clearPitchState(); wasOpen = false; humCleanSamples = 0
    }

    private func clearPitchState() {
        recentCount = 0; recentPos = 0; stableCount = 0; smoothed = nil; misses = 0
    }

    /// Processes any number of samples (split internally into chunks); returns the last reading.
    @discardableResult
    public func process(_ hop: UnsafeBufferPointer<Float>) -> PitchReading? {
        guard let base = hop.baseAddress else { return nil }
        var offset = 0
        var result: PitchReading?
        while offset < hop.count {
            let n = min(Self.maxChunk, hop.count - offset)
            result = step(base + offset, count: n)
            offset += n
        }
        return result
    }

    private func step(_ input: UnsafePointer<Float>, count: Int) -> PitchReading? {
        memcpy(scratch, input, count * MemoryLayout<Float>.size)
        conditioner.filter(scratch, count: count)
        // Slide the analysis window.
        if count >= windowSize {
            memcpy(window, scratch + (count - windowSize), windowSize * MemoryLayout<Float>.size)
        } else {
            memmove(window, window + count, (windowSize - count) * MemoryLayout<Float>.size)
            memcpy(window + (windowSize - count), scratch, count * MemoryLayout<Float>.size)
        }
        // Hop energy history.
        var e: Float = 0
        for i in 0..<count { e += scratch[i] * scratch[i] }
        for i in stride(from: 3, to: 0, by: -1) { energy[i] = energy[i - 1]; energyN[i] = energyN[i - 1] }
        energy[0] = Double(e); energyN[0] = count
        let nRecent = energyN[0] + energyN[1]
        let recentPow = Float((energy[0] + energy[1]) / Double(max(1, nRecent)))
        let rmsDB = SignalConditioner.powerToDB(recentPow)

        let open = conditioner.updateGate(rmsDB: rmsDB)
        defer { wasOpen = open }
        guard open else { clearPitchState(); return nil }

        let nPrior = energyN[2] + energyN[3]
        var onset = !wasOpen
        if !onset && nPrior > 0 {
            let priorPow = Float((energy[2] + energy[3]) / Double(nPrior))
            onset = SignalConditioner.powerToDB(recentPow) - SignalConditioner.powerToDB(priorPow) > onsetJumpDB
        }
        if onset {
            clearPitchState()
            ignoreRemaining = Int(onsetIgnoreSeconds * sampleRate)
            sinceOnset = 0
        }
        sinceOnset += count
        if ignoreRemaining > 0 {
            ignoreRemaining -= count
            if ignoreRemaining > 0 { return nil }
        }

        let estimate = detector.detect(UnsafeBufferPointer(start: window, count: windowSize), sampleRate: sampleRate)
        guard let est = estimate, est.clarity >= minClarity, est.frequency > 0 else {
            misses += 1
            if misses > 6 { clearPitchState() }
            return nil
        }
        if let mains = conditioner.mainsFrequency {
            let nearHum = [mains, 2 * mains].contains { abs(1200 * log2(est.frequency / $0)) <= Self.humToleranceCents }
            if nearHum {
                if est.clarity >= 0.95 { humCleanSamples += count } else { humCleanSamples = 0 }
                let elsewhere = smoothed.map { abs(1200 * log2($0 / est.frequency)) > 1200.0 / 12 } ?? false
                let genuine = humCleanSamples >= Int(0.15 * sampleRate) && !elsewhere
                if !genuine && (est.clarity < 0.9 || elsewhere) {
                    misses += 1
                    if misses > 6 { clearPitchState() }
                    return nil
                }
            } else { humCleanSamples = 0 }
        }
        misses = 0

        recent[recentPos] = est.frequency
        recentPos = (recentPos + 1) % 5
        recentCount = min(5, recentCount + 1)
        let med = median(latest: est.frequency)

        // Estimates from windows still containing pre-onset silence are less accurate.
        let windowSettled = sinceOnset >= windowSize + 1536
        var out = med
        if let s = smoothed {
            let dCents = 1200 * log2(med / s)
            var alpha = min(1, 0.15 + abs(dCents) / 15)
            if !windowSettled { alpha = 1 }   // follow the raw median until the window holds only the note
            if abs(dCents) > 50 { alpha = 1 }
            out = s * exp2(alpha * dCents / 1200)
        }
        smoothed = out

        // Stable: last 4 median outputs within 2 cents, high clarity.
        stableBuf[stableCount % 4] = med
        stableCount += 1
        var stable = false
        if stableCount >= 4 && windowSettled {
            var lo = stableBuf[0], hi = stableBuf[0]
            for i in 1..<4 { lo = min(lo, stableBuf[i]); hi = max(hi, stableBuf[i]) }
            stable = 1200 * log2(hi / lo) <= 2 && est.clarity >= 0.9
        }
        return PitchReading(frequency: out, clarity: est.clarity, rmsDB: rmsDB, isStable: stable)
    }

    /// Median of the last up to 5 raw estimates (just the latest while fewer than 3 exist).
    private func median(latest: Double) -> Double {
        guard recentCount >= 3 else { return latest }
        for i in 0..<recentCount { sortBuf[i] = recent[i] }
        for i in 1..<recentCount {
            let v = sortBuf[i]; var j = i - 1
            while j >= 0 && sortBuf[j] > v { sortBuf[j + 1] = sortBuf[j]; j -= 1 }
            sortBuf[j + 1] = v
        }
        return sortBuf[recentCount / 2]
    }
}
