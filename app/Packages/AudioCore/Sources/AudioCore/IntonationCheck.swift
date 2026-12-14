import Foundation

public enum IntonationVerdict: Equatable, Sendable {
    case good
    /// Fretted note sharp: string is effectively too short.
    case sharp
    /// Fretted note flat: string is effectively too long.
    case flat

    public static let toleranceCents = 3.0

    public init(cents: Double) {
        self = abs(cents) <= Self.toleranceCents ? .good : (cents > 0 ? .sharp : .flat)
    }

    public var advice: String {
        switch self {
        case .good: "Good"
        case .sharp: "Move the saddle toward the bridge (lengthen the string)"
        case .flat: "Move the saddle toward the neck (shorten the string)"
        }
    }
}

public struct IntonationResult: Equatable, Sendable {
    public var string: Int
    public var harmonic: Double
    public var fretted: Double
    /// fretted - harmonic, in cents.
    public var cents: Double { Harmonics.cents(fretted, over: harmonic) }
    public var verdict: IntonationVerdict { IntonationVerdict(cents: cents) }
}

/// Guided string-by-string intonation check (12th-fret harmonic vs fretted 12th fret).
public struct IntonationCheck: Sendable {
    public enum Step: Equatable, Sendable {
        case harmonic(string: Int)
        case fretted(string: Int)
        case result(IntonationResult)
        case finished
    }

    /// Open-string target frequencies, lowest first.
    public let targets: [Double]
    public private(set) var step: Step
    public private(set) var results: [IntonationResult] = []
    public var collector: StableReadingCollector
    private var harmonic: Double?

    public init(targets: [Double], startingAt string: Int = 0) {
        self.targets = targets
        step = targets.indices.contains(string) ? .harmonic(string: string) : .finished
        collector = StableReadingCollector()
        updateWindow()
    }

    public var currentString: Int? {
        switch step {
        case .harmonic(let s), .fretted(let s): s
        case .result(let r): r.string
        case .finished: nil
        }
    }

    public var instruction: String {
        switch step {
        case .harmonic: "Play the 12th-fret harmonic"
        case .fretted: "Fret the 12th fret"
        case .result(let r): r.verdict.advice
        case .finished: "Check complete"
        }
    }

    public var progress: Double { collector.progress }

    /// Feeds one pitch frame. Captures advance harmonic -> fretted -> result automatically.
    public mutating func feed(frequency: Double?, now: TimeInterval) {
        switch step {
        case .harmonic(let s):
            if let f = collector.feed(frequency, now: now) { harmonic = f; step = .fretted(string: s); updateWindow() }
        case .fretted(let s):
            if let f = collector.feed(frequency, now: now), let h = harmonic {
                let r = IntonationResult(string: s, harmonic: h, fretted: f)
                results.removeAll { $0.string == s }
                results.append(r)
                step = .result(r)
            }
        case .result, .finished: break
        }
    }

    /// Repeats the current string from the harmonic.
    public mutating func retry() {
        guard let s = currentString else { return }
        harmonic = nil; collector.reset(); step = .harmonic(string: s); updateWindow()
    }

    /// Moves on to the next string, or finishes.
    public mutating func next() {
        guard let s = currentString else { return }
        harmonic = nil; collector.reset()
        step = targets.indices.contains(s + 1) ? .harmonic(string: s + 1) : .finished
        updateWindow()
    }

    private mutating func updateWindow() {
        guard let s = currentString, targets.indices.contains(s) else { collector.expected = nil; return }
        let c = targets[s] * 2
        // The octave of the target, within +-100 cents (rejects fundamentals and other strings).
        collector.expected = (c * pow(2, -100 / 1200))...(c * pow(2, 100 / 1200))
    }
}
