/// Result of a pitch analysis pass.
public struct PitchEstimate: Sendable, Equatable {
    public var frequency: Double
    /// Confidence in 0...1.
    public var clarity: Float

    public init(frequency: Double, clarity: Float) {
        self.frequency = frequency
        self.clarity = clarity
    }
}

/// Monophonic pitch detector. Implementations run off the audio thread.
public protocol PitchDetector: Sendable {
    func detect(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) -> PitchEstimate?
}

/// Placeholder detector until the real algorithm lands.
public struct NullPitchDetector: PitchDetector {
    public init() {}
    public func detect(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) -> PitchEstimate? { nil }
}
