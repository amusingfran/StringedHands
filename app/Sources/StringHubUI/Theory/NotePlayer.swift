import AVFoundation
import Foundation
import StringHubKit

/// Plays single notes and strummed chords for the reference pages (chords, scales, piano).
/// It uses the "Realistic" SoundFont when it has been downloaded, and the system's built-in
/// sampler sound otherwise. The audio engine starts on the first note and stops a few seconds
/// after the last one, so it costs nothing while the pages are only being read.
@MainActor
final class NotePlayer {
    static let shared = NotePlayer()

    enum Voice: UInt8 {
        case piano = 0
        case nylon = 24
        case steel = 25
    }

    private var engine: AVAudioEngine?
    private var sampler: AVAudioUnitSampler?
    private var loadedVoice: Voice?
    private var stopTask: Task<Void, Never>?
    private var pending: [Task<Void, Never>] = []

    private init() {}

    /// Play `notes` (MIDI) together, or one after another `strum` seconds apart.
    func play(_ notes: [Int], voice: Voice, strum: Double = 0, length: Double = 1.6, velocity: UInt8 = 92) {
        guard let s = ready(voice) else { return }
        pending.forEach { $0.cancel() }
        pending.removeAll()
        for (i, n) in notes.enumerated() {
            let note = UInt8(max(0, min(127, n)))
            let delay = strum * Double(i)
            let t = Task { @MainActor in
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled else { return }
                s.startNote(note, withVelocity: velocity, onChannel: 0)
                try? await Task.sleep(for: .seconds(length))
                s.stopNote(note, onChannel: 0)
            }
            pending.append(t)
        }
        scheduleStop(after: strum * Double(notes.count) + length + 3)
    }

    private func ready(_ voice: Voice) -> AVAudioUnitSampler? {
        stopTask?.cancel()
        if engine == nil {
            let e = AVAudioEngine()
            let s = AVAudioUnitSampler()
            e.attach(s)
            e.connect(s, to: e.mainMixerNode, format: nil)
            e.mainMixerNode.outputVolume = 0.9
            do { try e.start() } catch { return nil }
            engine = e
            sampler = s
            loadedVoice = nil
        }
        guard let s = sampler else { return nil }
        if loadedVoice != voice {
            let sf = SoundFonts.defaultDirectory().appendingPathComponent("GeneralUser-GS.sf2")
            if FileManager.default.fileExists(atPath: sf.path) {
                try? s.loadSoundBankInstrument(at: sf, program: voice.rawValue,
                                               bankMSB: 0x79, bankLSB: 0) // melodic bank
            }
            loadedVoice = voice
        }
        return s
    }

    private func scheduleStop(after seconds: Double) {
        stopTask?.cancel()
        stopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.engine?.stop()
            self.engine = nil
            self.sampler = nil
            self.loadedVoice = nil
        }
    }
}
