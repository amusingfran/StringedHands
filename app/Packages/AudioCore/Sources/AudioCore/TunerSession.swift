import Foundation

public enum TunerMode: String, Sendable, CaseIterable { case preset, chromatic }

/// Pure tuner logic (no audio, no UI): maps frequencies to targets and tracks in-tune state.
/// Time is injected so it can be tested with a fake clock.
public struct TunerSession: Sendable {
    public static let a4Range: ClosedRange<Double> = 415...466
    public static let semitoneRange: ClosedRange<Int> = -12...12
    public static let stringOffsetRange: ClosedRange<Int> = -12...12
    public static let centsRange: ClosedRange<Double> = -50...50

    public var mode: TunerMode = .preset
    public var a4: Double = 440
    public var tuning: Tuning
    public var semitoneOffset = 0
    public var centsOffset = 0.0
    /// Extra semitone shift applied to individual strings (index-aligned with `tuning.strings`).
    public var stringOffsets: [Int] = []
    /// Manual mode: index of the locked string, nil for auto-detect.
    public var lockedString: Int?

    public var enterThresholdCents = 2.0
    public var exitThresholdCents = 4.0
    public var dwellSeconds = 0.3
    /// How long the last reading stays on screen after the signal disappears.
    public var holdSeconds = 0.4

    public private(set) var doneStrings: Set<Int> = []
    public private(set) var detectedString: Int?
    public private(set) var frequency: Double?
    /// Deviation from the target (preset) or the nearest note (chromatic).
    public private(set) var cents: Double?
    public private(set) var noteIndex: Int?
    public private(set) var octave: Int?
    public private(set) var isInTune = false

    private var inTuneSince: TimeInterval?
    private var lastSignal: TimeInterval?
    private var lastKey: Int?

    public init(tuning: Tuning = Tuning.defaultTuning(for: .guitar6)) { self.tuning = tuning }

    public var targetFrequencies: [Double] {
        tuning.frequencies(a4: a4, semitoneOffset: semitoneOffset, centsOffset: centsOffset, stringOffsets: stringOffsets)
    }

    /// MIDI note of string `i` after global and per-string transposition.
    public func midi(forString i: Int) -> Int {
        tuning.strings[i] + semitoneOffset + (stringOffsets.indices.contains(i) ? stringOffsets[i] : 0)
    }

    /// Drives the tracker's analysis window length.
    public var lowestTargetFrequency: Double {
        mode == .chromatic ? 30 : (targetFrequencies.min() ?? 70)
    }

    public var allDone: Bool { !tuning.strings.isEmpty && doneStrings.count == tuning.strings.count }

    public mutating func resetProgress() {
        doneStrings = []; clearReading(); lockedString = nil
    }

    /// Clears the live reading (keeps done strings and lock).
    public mutating func clearLive() { clearReading() }

    private mutating func clearReading() {
        frequency = nil; cents = nil; noteIndex = nil; octave = nil; detectedString = nil
        isInTune = false; inTuneSince = nil; lastKey = nil
    }

    public static func nearestString(frequency: Double, targets: [Double]) -> Int? {
        targets.indices.min { abs(log2(frequency / targets[$0])) < abs(log2(frequency / targets[$1])) }
    }

    public mutating func update(frequency f: Double?, now: TimeInterval) {
        guard let f, f > 0, f.isFinite else {
            if let last = lastSignal, now - last < holdSeconds { return }
            clearReading(); return
        }
        let previousSignal = lastSignal
        lastSignal = now
        let previousFrequency = frequency
        frequency = f
        let key: Int
        switch mode {
        case .chromatic:
            guard let r = NoteMapper.reading(frequency: f, a4: a4) else { clearReading(); return }
            noteIndex = r.noteIndex; octave = r.octave; cents = r.cents
            detectedString = nil
            key = r.midi
        case .preset:
            let targets = targetFrequencies
            let idx = lockedString.flatMap { targets.indices.contains($0) ? $0 : nil }
                ?? Self.nearestString(frequency: f, targets: targets)
            guard let idx else { clearReading(); return }
            // In Auto, a reading more than 3½ semitones from every string is a detection glitch
            // (a sub-harmonic, the detector's floor), not a string to show at −600 cents. Treat it
            // as silence. A locked string still shows any distance, to tune up from far away.
            if lockedString == nil, abs(1200 * log2(f / targets[idx])) > 350 {
                lastSignal = previousSignal
                frequency = previousFrequency
                if let last = previousSignal, now - last < holdSeconds { return }
                clearReading(); return
            }
            let m = midi(forString: idx)
            noteIndex = ((m % 12) + 12) % 12
            octave = Int((Double(m) / 12).rounded(.down)) - 1
            cents = 1200 * log2(f / targets[idx])
            detectedString = idx
            key = idx
        }
        if key != lastKey { inTuneSince = nil; isInTune = false; lastKey = key }
        let a = abs(cents ?? 100)
        if a > exitThresholdCents {
            inTuneSince = nil; isInTune = false
        } else if a <= enterThresholdCents {
            if inTuneSince == nil { inTuneSince = now }
            if !isInTune, let s = inTuneSince, now - s >= dwellSeconds {
                isInTune = true
                if mode == .preset, let d = detectedString { doneStrings.insert(d) }
            }
        } else if !isInTune {
            inTuneSince = nil
        }
    }
}
