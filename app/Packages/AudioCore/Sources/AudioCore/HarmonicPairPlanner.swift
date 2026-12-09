import Foundation

/// Two adjacent strings and the harmonics whose pitches should coincide.
public struct HarmonicPair: Equatable, Sendable {
    public var lowIndex: Int
    public var highIndex: Int
    public var lowHarmonic: Int
    public var highHarmonic: Int
    /// Equal-temperament mismatch of the pair (cents) = 1200*log2(lowHarmonic*fLow / (highHarmonic*fHigh)).
    public var expectedCents: Double
    public var lowFrets: [Int] { Harmonics.frets(harmonic: lowHarmonic) }
    public var highFrets: [Int] { Harmonics.frets(harmonic: highHarmonic) }
    public var lowFretText: String { Harmonics.fretText(harmonic: lowHarmonic) }
    public var highFretText: String { Harmonics.fretText(harmonic: highHarmonic) }
}

public enum HarmonicPairPlanner {
    public static let maxHarmonic = 6

    /// One pair per adjacent string couple. A pair is nil-free: harmonics <= 6 within one semitone are required,
    /// pairs without a match are skipped.
    public static func pairs(frequencies f: [Double]) -> [HarmonicPair] {
        guard f.count > 1 else { return [] }
        return (0..<(f.count - 1)).compactMap { pair(low: f[$0], high: f[$0 + 1], lowIndex: $0) }
    }

    static func pair(low: Double, high: Double, lowIndex: Int) -> HarmonicPair? {
        var best: (pair: HarmonicPair, cost: Double)?
        for h1 in 2...maxHarmonic {
            for h2 in 2...maxHarmonic {
                let err = Harmonics.cents(Double(h1) * low, over: Double(h2) * high)
                guard abs(err) <= 100 else { continue }
                // Prefer simple (low) harmonics; tolerate up to ~25 cents of temperament error.
                let cost = Double(h1 + h2) * 100 + (abs(err) > 25 ? 1000 + abs(err) : abs(err))
                if best == nil || cost < best!.cost {
                    best = (HarmonicPair(lowIndex: lowIndex, highIndex: lowIndex + 1, lowHarmonic: h1, highHarmonic: h2,
                                         expectedCents: err), cost)
                }
            }
        }
        return best?.pair
    }
}

public enum PairVerdict: Equatable, Sendable {
    case good, highSharp, highFlat

    public init(errorCents: Double) {
        self = abs(errorCents) <= IntonationVerdict.toleranceCents ? .good : (errorCents > 0 ? .highSharp : .highFlat)
    }

    public var advice: String {
        switch self {
        case .good: "Bien"
        case .highSharp: "La cuerda más aguda está alta: aflójala un poco"
        case .highFlat: "La cuerda más aguda está baja: tensa un poco"
        }
    }
}

public struct PairResult: Equatable, Sendable {
    public var pair: HarmonicPair
    public var lowMeasured: Double
    public var highMeasured: Double
    /// Beat between the two harmonics (cents), high minus low, in harmonic pitch.
    public var differenceCents: Double { Harmonics.cents(highMeasured, over: lowMeasured) }
    /// How far the higher string is from where it should be relative to the lower (reference), in cents.
    public var errorCents: Double { differenceCents + pair.expectedCents }
    public var verdict: PairVerdict { PairVerdict(errorCents: errorCents) }
}

/// Wizard over all adjacent pairs: lower string harmonic, then higher string harmonic.
public struct HarmonicPairCheck: Sendable {
    public enum Step: Equatable, Sendable {
        case lowHarmonic(pair: Int)
        case highHarmonic(pair: Int)
        case result(PairResult)
        case finished
    }

    public let targets: [Double]
    public let pairs: [HarmonicPair]
    public private(set) var step: Step
    public private(set) var results: [PairResult] = []
    public var collector = StableReadingCollector()
    private var low: Double?

    public init(targets: [Double]) {
        self.targets = targets
        pairs = HarmonicPairPlanner.pairs(frequencies: targets)
        step = pairs.isEmpty ? .finished : .lowHarmonic(pair: 0)
        updateWindow()
    }

    public var currentPair: HarmonicPair? {
        switch step {
        case .lowHarmonic(let p), .highHarmonic(let p): pairs[p]
        case .result(let r): r.pair
        case .finished: nil
        }
    }

    public var instruction: String {
        guard let p = currentPair else { return "Chequeo completo" }
        switch step {
        case .lowHarmonic: return "Cuerda \(p.lowIndex + 1): armónico en el \(p.lowFretText)"
        case .highHarmonic: return "Cuerda \(p.highIndex + 1): armónico en el \(p.highFretText)"
        case .result(let r): return r.verdict.advice
        case .finished: return "Chequeo completo"
        }
    }

    public var progress: Double { collector.progress }

    public mutating func feed(frequency: Double?, now: TimeInterval) {
        switch step {
        case .lowHarmonic(let p):
            if let f = collector.feed(frequency, now: now) { low = f; step = .highHarmonic(pair: p); updateWindow() }
        case .highHarmonic(let p):
            if let f = collector.feed(frequency, now: now), let l = low {
                let r = PairResult(pair: pairs[p], lowMeasured: l, highMeasured: f)
                results.removeAll { $0.pair.lowIndex == r.pair.lowIndex }
                results.append(r)
                step = .result(r)
            }
        case .result, .finished: break
        }
    }

    public mutating func retry() {
        guard let p = currentPair, let i = pairs.firstIndex(of: p) else { return }
        low = nil; collector.reset(); step = .lowHarmonic(pair: i); updateWindow()
    }

    public mutating func next() {
        guard let p = currentPair, let i = pairs.firstIndex(of: p) else { return }
        low = nil; collector.reset()
        step = pairs.indices.contains(i + 1) ? .lowHarmonic(pair: i + 1) : .finished
        updateWindow()
    }

    private mutating func updateWindow() {
        let semitone = pow(2, 100.0 / 1200)
        switch step {
        case .lowHarmonic(let i):
            let c = Double(pairs[i].lowHarmonic) * targets[pairs[i].lowIndex]
            collector.expected = (c / semitone)...(c * semitone)
        case .highHarmonic(let i):
            let c = Double(pairs[i].highHarmonic) * targets[pairs[i].highIndex]
            collector.expected = (c / semitone)...(c * semitone)
        default: collector.expected = nil
        }
    }
}
