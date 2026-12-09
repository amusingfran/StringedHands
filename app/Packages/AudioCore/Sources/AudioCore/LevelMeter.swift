import Accelerate
import Foundation
import Synchronization

/// Level math on raw sample pointers (safe for the audio thread: no allocation, no locks).
public enum LevelMath {
    public static let floorDB: Float = -120

    public static func dB(_ linear: Float) -> Float {
        linear <= 1e-6 ? floorDB : max(floorDB, 20 * log10(linear))
    }

    /// Folds `count` samples into a running peak (|x| max) and sum of squares.
    public static func accumulate(_ p: UnsafePointer<Float>, count: Int, peak: inout Float, sumSq: inout Float) {
        guard count > 0 else { return }
        var m: Float = 0, s: Float = 0
        vDSP_maxmgv(p, 1, &m, vDSP_Length(count))
        vDSP_svesq(p, 1, &s, vDSP_Length(count))
        peak = max(peak, m)
        sumSq += s
    }

    /// Same as `accumulate`, for the per-frame average of `channelCount` channels. `scratch` must hold `scratchCapacity` floats.
    public static func accumulateMix(channels: UnsafePointer<UnsafeMutablePointer<Float>>, channelCount: Int, count: Int,
                                     scratch: UnsafeMutablePointer<Float>, scratchCapacity: Int,
                                     peak: inout Float, sumSq: inout Float) {
        guard channelCount > 0, scratchCapacity > 0 else { return }
        var inv = 1 / Float(channelCount)
        var offset = 0
        while offset < count {
            let c = min(scratchCapacity, count - offset)
            scratch.update(from: channels[0] + offset, count: c)
            for ch in 1..<max(1, channelCount) { vDSP_vadd(scratch, 1, channels[ch] + offset, 1, scratch, 1, vDSP_Length(c)) }
            vDSP_vsmul(scratch, 1, &inv, scratch, 1, vDSP_Length(c))
            accumulate(scratch, count: c, peak: &peak, sumSq: &sumSq)
            offset += c
        }
    }

    public static func measure(_ samples: [Float]) -> (peak: Float, rms: Float) {
        var peak: Float = 0, sumSq: Float = 0
        samples.withUnsafeBufferPointer { b in
            if let base = b.baseAddress { accumulate(base, count: b.count, peak: &peak, sumSq: &sumSq) }
        }
        return (peak, samples.isEmpty ? 0 : (sumSq / Float(samples.count)).squareRoot())
    }
}

/// Lock-free hand-off of the latest levels from the tap to the UI timer.
/// Linear non-negative floats: their bit patterns order like their values, so peak-max works on the raw bits.
public final class LevelProbe: Sendable {
    private let peakBits = Atomic<UInt32>(0)
    private let rmsBits = Atomic<UInt32>(0)
    public init() {}

    /// Audio thread.
    public func publish(peak: Float, rms: Float) {
        let new = peak.bitPattern
        var cur = peakBits.load(ordering: .relaxed)
        while new > cur {
            let r = peakBits.compareExchange(expected: cur, desired: new, ordering: .relaxed)
            if r.exchanged { break }
            cur = r.original
        }
        rmsBits.store(rms.bitPattern, ordering: .relaxed)
    }

    /// UI side: peak since the last call (reset), latest RMS.
    public func take() -> (peak: Float, rms: Float) {
        (Float(bitPattern: peakBits.exchange(0, ordering: .relaxed)), Float(bitPattern: rmsBits.load(ordering: .relaxed)))
    }
}

/// UI-side meter model: peak-hold decay, clip latch and low-signal warning. Time is injected.
public struct LevelMeterState: Sendable, Equatable {
    public enum Warning: Sendable, Equatable { case clipping, low }

    public static let displayFloorDB: Float = -80
    public var clipThresholdDB: Float = -0.5
    public var lowThresholdDB: Float = -50
    public var clipLatchSeconds = 1.0
    public var lowDelaySeconds = 2.0
    public var decayDBPerSecond: Float = 40

    public private(set) var peakDB = LevelMeterState.displayFloorDB
    public private(set) var rmsDB = LevelMeterState.displayFloorDB
    public private(set) var isClipping = false
    public private(set) var isLow = false
    private var lastUpdate: TimeInterval?
    private var clipUntil: TimeInterval = -.infinity
    private var belowSince: TimeInterval?

    public init() {}

    public var warning: Warning? { isClipping ? .clipping : (isLow ? .low : nil) }

    /// `gateOpen`: a pitch is currently being detected.
    public mutating func update(peak: Float, rms: Float, now: TimeInterval, gateOpen: Bool) {
        let dt = Float(lastUpdate.map { max(0, now - $0) } ?? 0)
        lastUpdate = now
        let p = LevelMath.dB(peak), r = LevelMath.dB(rms)
        peakDB = max(p, peakDB - decayDBPerSecond * dt, Self.displayFloorDB)
        rmsDB = max(r, rmsDB - decayDBPerSecond * dt, Self.displayFloorDB)
        if p >= clipThresholdDB { clipUntil = now + clipLatchSeconds }
        isClipping = now < clipUntil
        if r < lowThresholdDB { belowSince = belowSince ?? now } else { belowSince = nil }
        isLow = belowSince.map { gateOpen || now - $0 >= lowDelaySeconds } ?? false
    }

    public mutating func reset() { self = LevelMeterState() }
}
