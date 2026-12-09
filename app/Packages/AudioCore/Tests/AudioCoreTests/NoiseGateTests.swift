import Testing
@testable import AudioCore

@Suite struct NoiseGateTests {
    /// A phone mic can sit above the absolute -60 dBFS threshold (mains hum, preamp noise).
    /// The auto gate must still learn that floor and close, or hum is reported as a note.
    @Test func closesOnSteadyNoiseAboveAbsoluteThreshold() {
        let c = SignalConditioner(sampleRate: 48000)
        var open = true
        for i in 0..<400 { open = c.updateGate(rmsDB: -55 + Float(i % 3) - 1) }
        #expect(!open)
        #expect(c.noiseFloorDB > -58)
        // A plucked string well above the floor still opens it and stays open while it rings.
        var openCount = 0
        for _ in 0..<240 { if c.updateGate(rmsDB: -30) { openCount += 1 } }
        #expect(openCount == 240)
    }
}
