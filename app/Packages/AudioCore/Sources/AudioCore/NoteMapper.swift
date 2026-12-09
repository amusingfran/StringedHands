import Foundation

public enum NoteNaming: String, Sendable, CaseIterable { case anglo, latin }

public struct NoteReading: Sendable, Equatable {
    /// MIDI note number of the nearest note (A4 = 69).
    public let midi: Int
    /// 0 = C ... 11 = B.
    public let noteIndex: Int
    /// Scientific pitch octave (C4 = middle C).
    public let octave: Int
    /// Deviation from the nearest note, -50...+50. Positive = sharp.
    public let cents: Double
}

public enum NoteMapper {
    public static let angloNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    public static let latinNames = ["Do", "Do#", "Re", "Re#", "Mi", "Fa", "Fa#", "Sol", "Sol#", "La", "La#", "Si"]

    /// Fractional MIDI number for a frequency.
    public static func fractionalMIDI(frequency: Double, a4: Double = 440) -> Double {
        69 + 12 * log2(frequency / a4)
    }

    public static func frequency(midi: Int, a4: Double = 440) -> Double {
        a4 * pow(2, Double(midi - 69) / 12)
    }

    public static func reading(frequency: Double, a4: Double = 440) -> NoteReading? {
        guard frequency > 0, frequency.isFinite, a4 > 0 else { return nil }
        let exact = fractionalMIDI(frequency: frequency, a4: a4)
        let midi = Int(exact.rounded())
        let index = ((midi % 12) + 12) % 12
        let octave = Int((Double(midi) / 12).rounded(.down)) - 1
        return NoteReading(midi: midi, noteIndex: index, octave: octave, cents: (exact - Double(midi)) * 100)
    }

    public static func name(noteIndex: Int, naming: NoteNaming = .anglo) -> String {
        let i = ((noteIndex % 12) + 12) % 12
        return naming == .anglo ? angloNames[i] : latinNames[i]
    }
}
