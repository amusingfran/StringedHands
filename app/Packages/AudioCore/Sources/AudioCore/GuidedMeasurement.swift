import Foundation

/// Collects frames until it has a stable reading: the median of ~`duration` seconds of frames
/// that agree with each other within `toleranceCents`.
public struct StableReadingCollector: Sendable {
    public var duration = 0.5
    public var toleranceCents = 12.0
    public var minFrames = 5
    /// Accepted window around the expected frequency (cents); frames outside are ignored.
    public var expected: ClosedRange<Double>?

    private var samples: [(t: TimeInterval, f: Double)] = []
    /// After a capture the next one needs a silent frame (a new pluck), so one note is never counted twice.
    private var awaitingGap = false

    public init(duration: Double = 0.5, toleranceCents: Double = 12, minFrames: Int = 5) {
        self.duration = duration; self.toleranceCents = toleranceCents; self.minFrames = minFrames
    }

    /// 0...1 progress toward a capture, for UI.
    public var progress: Double {
        guard let first = samples.first, let last = samples.last else { return 0 }
        return min(1, (last.t - first.t) / duration)
    }

    public mutating func reset() { samples = []; awaitingGap = false }

    /// Feeds one frame (nil = no signal). Returns the median once stable for long enough.
    public mutating func feed(_ frequency: Double?, now: TimeInterval) -> Double? {
        guard let f = frequency, f > 0, f.isFinite else { samples = []; awaitingGap = false; return nil }
        guard !awaitingGap, expected.map({ $0.contains(f) }) ?? true else { samples = []; return nil }
        if let m = median, abs(1200 * log2(f / m)) > toleranceCents { samples = [] }
        samples.append((now, f))
        guard let first = samples.first, now - first.t >= duration, samples.count >= minFrames else { return nil }
        let result = median
        samples = []
        awaitingGap = true
        return result
    }

    private var median: Double? {
        guard !samples.isEmpty else { return nil }
        let s = samples.map(\.f).sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

/// Fret positions that sound natural harmonic number n (n = 2 is the octave).
public enum Harmonics {
    public static func frets(harmonic n: Int) -> [Int] {
        switch n { case 2: [12]; case 3: [7, 19]; case 4: [5]; case 5: [4, 9]; case 6: [3]; default: [] }
    }

    public static func fretText(harmonic n: Int) -> String {
        let f = frets(harmonic: n)
        return f.count == 1 ? "traste \(f[0])" : "traste \(f.map(String.init).joined(separator: " o "))"
    }

    public static func cents(_ a: Double, over b: Double) -> Double { 1200 * log2(a / b) }
}
