import Foundation

/// DC removal, gentle 2nd-order high-pass, RMS metering and an auto-calibrating noise gate.
/// One instance belongs to one analysis queue; nothing here allocates after init.
public final class SignalConditioner: @unchecked Sendable {
    /// Manual minimum gate-open threshold in dBFS.
    public var gateThresholdDB: Float = -60
    /// When true, the gate opens at `noiseFloorDB + marginDB` if that exceeds `gateThresholdDB`.
    public var autoCalibrate = true
    public var marginDB: Float = 10
    public var hysteresisDB: Float = 3
    public private(set) var noiseFloorDB: Float = -120
    public private(set) var isGateOpen = false

    // DC blocker y[n] = x[n] - x[n-1] + R y[n-1]
    private var dcX: Float = 0, dcY: Float = 0
    private let dcR: Float = 0.999
    // Biquad high-pass (Butterworth), transposed direct form II.
    private var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    private var z1: Float = 0, z2: Float = 0

    // Mains hum notches (fundamental + 2nd + 3rd harmonic), cascaded RBJ biquads in Double, TDF-II.
    // Coefficients per section: b0 (= b2), b1 (= a1), a2. Preallocated; touched only on the analysis queue.
    private static let notchSections = 3
    private static let notchQ = 30.0
    private let notchCoef: UnsafeMutablePointer<Double>   // 3 per section
    private let notchState: UnsafeMutablePointer<Double>  // 2 per section
    private var notchActive = 0
    private let sampleRate: Double
    /// Mains frequency currently notched out (nil = filter off).
    public private(set) var mainsFrequency: Double?

    private static let historyCount = 128
    private let history: UnsafeMutablePointer<Float>
    private let sorted: UnsafeMutablePointer<Float>
    private var historyPos = 0
    /// False until the first measurement seeds the whole history (so the floor starts at the real noise level).
    private var primed = false
    private var openHops = 0
    /// While the gate is open the floor still learns, but only from every Nth hop, so a sustained note
    /// can't drag the floor up while a constant noise source above `gateThresholdDB` (e.g. mains hum on a
    /// phone mic) can't hold the gate open forever.
    private static let openLearnDecimation = 8

    public init(sampleRate: Double, highPassFrequency: Double = 25) {
        self.sampleRate = sampleRate
        notchCoef = .allocate(capacity: Self.notchSections * 3)
        notchCoef.initialize(repeating: 0, count: Self.notchSections * 3)
        notchState = .allocate(capacity: Self.notchSections * 2)
        notchState.initialize(repeating: 0, count: Self.notchSections * 2)
        history = .allocate(capacity: Self.historyCount)
        sorted = .allocate(capacity: Self.historyCount)
        history.initialize(repeating: -120, count: Self.historyCount)
        sorted.initialize(repeating: -120, count: Self.historyCount)
        let w0 = 2 * Double.pi * highPassFrequency / sampleRate
        let alpha = sin(w0) / (2 * 0.70710678)
        let c = cos(w0), a0 = 1 + alpha
        b0 = Float((1 + c) / 2 / a0); b1 = Float(-(1 + c) / a0); b2 = b0
        a1 = Float(-2 * c / a0); a2 = Float((1 - alpha) / a0)
    }

    deinit { history.deallocate(); sorted.deallocate(); notchCoef.deallocate(); notchState.deallocate() }

    /// Enables narrow notches at `f`, 2f and 3f (nil = off). Call only from the owning analysis queue.
    public func setMainsFrequency(_ f: Double?) {
        guard f != mainsFrequency else { return }
        mainsFrequency = f
        notchState.update(repeating: 0, count: Self.notchSections * 2)
        notchActive = 0
        guard let f, f > 0 else { return }
        for k in 1...Self.notchSections {
            let fk = f * Double(k)
            guard fk < sampleRate * 0.45 else { break }
            let w0 = 2 * Double.pi * fk / sampleRate
            let alpha = sin(w0) / (2 * Self.notchQ)
            let c = cos(w0), a0 = 1 + alpha
            let i = notchActive * 3
            notchCoef[i] = 1 / a0; notchCoef[i + 1] = -2 * c / a0; notchCoef[i + 2] = (1 - alpha) / a0
            notchActive += 1
        }
    }

    public func reset() {
        dcX = 0; dcY = 0; z1 = 0; z2 = 0
        notchState.update(repeating: 0, count: Self.notchSections * 2)
        isGateOpen = false; noiseFloorDB = -120
        history.update(repeating: -120, count: Self.historyCount)
        primed = false; openHops = 0
    }

    /// Removes DC and rumble in place.
    public func filter(_ p: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            let x = p[i]
            let dc = x - dcX + dcR * dcY
            dcX = x; dcY = dc
            let y = b0 * dc + z1
            z1 = b1 * dc - a1 * y + z2
            z2 = b2 * dc - a2 * y
            var v = Double(y)
            for k in 0..<notchActive {
                let b0 = notchCoef[k * 3], b1 = notchCoef[k * 3 + 1], a2 = notchCoef[k * 3 + 2]
                let o = b0 * v + notchState[k * 2]
                notchState[k * 2] = b1 * v - b1 * o + notchState[k * 2 + 1]
                notchState[k * 2 + 1] = b0 * v - a2 * o
                v = o
            }
            p[i] = Float(v)
        }
    }

    public static func rmsDB(_ p: UnsafePointer<Float>, count: Int) -> Float {
        guard count > 0 else { return -120 }
        var s: Float = 0
        for i in 0..<count { s += p[i] * p[i] }
        return powerToDB(s / Float(count))
    }

    @inline(__always)
    public static func powerToDB(_ power: Float) -> Float { 10 * log10(max(power, 1e-12)) }

    /// Feeds one RMS measurement (dBFS) and returns the gate state, with hysteresis.
    /// The noise floor only learns from values seen while the gate is closed.
    public func updateGate(rmsDB: Float) -> Bool {
        if autoCalibrate && !primed {
            history.update(repeating: rmsDB, count: Self.historyCount)
            primed = true
        }
        var learn = !isGateOpen
        if isGateOpen { openHops += 1; learn = openHops % Self.openLearnDecimation == 0 } else { openHops = 0 }
        if autoCalibrate && learn {
            history[historyPos] = rmsDB
            historyPos = (historyPos + 1) % Self.historyCount
            sorted.update(from: history, count: Self.historyCount)
            for i in 1..<Self.historyCount {   // insertion sort, 128 elements
                let v = sorted[i]; var j = i - 1
                while j >= 0 && sorted[j] > v { sorted[j + 1] = sorted[j]; j -= 1 }
                sorted[j + 1] = v
            }
            noiseFloorDB = sorted[Self.historyCount / 10]   // 10th percentile
        }
        let open = autoCalibrate ? max(gateThresholdDB, noiseFloorDB + marginDB) : gateThresholdDB
        isGateOpen = isGateOpen ? rmsDB > open - hysteresisDB : rmsDB > open
        return isGateOpen
    }
}
