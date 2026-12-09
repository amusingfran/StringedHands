import AVFoundation
import Foundation
import os

public enum ToneKind: String, Sendable, CaseIterable {
    case sine, pluck
    var synthKind: ToneSynth.Kind { self == .sine ? .sine : .pluck }
}

/// Plays a reference tone on its own AVAudioEngine (never touches the tuner's input engine).
/// macOS: honours `outputUID`; iOS: follows the active audio route.
@MainActor
public final class ReferenceTonePlayer {
    public static let duration = ToneSynth.duration
    public private(set) var isPlaying = false
    public var kind: ToneKind = .pluck
    /// Saved output device UID (macOS). nil = system default.
    public var outputUID: String?
    /// Called on every playing/stopped transition (including natural end).
    public var onPlayingChange: ((Bool) -> Void)?

    private var engine: AVAudioEngine?
    private var synth: ToneSynth?
    private var endTask: Task<Void, Never>?
    private var teardownTask: Task<Void, Never>?
    private var configObserver: (any NSObjectProtocol)?
    private static let log = Logger(subsystem: "Afinador.AudioCore", category: "tone")

    public init() {}

    /// Starts (or retriggers) the tone at `frequency` Hz.
    public func play(frequency: Double) {
        teardownTask?.cancel()
        if engine?.isRunning != true { guard startEngine() else { return } }
        synth?.trigger(frequency: frequency, kind: kind.synthKind)
        setPlaying(true)
        endTask?.cancel()
        endTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.duration + 0.05))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    public func stop() {
        guard isPlaying else { return }
        endTask?.cancel()
        synth?.release()
        setPlaying(false)
        teardownTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            self?.tearDown()
        }
    }

    private func finish() {
        tearDown()
        setPlaying(false)
    }

    private func setPlaying(_ p: Bool) {
        guard p != isPlaying else { return }
        isPlaying = p
        onPlayingChange?(p)
    }

    /// Built in a nonisolated context on purpose: a closure created inside this @MainActor class would
    /// inherit main-actor isolation, and Swift traps when the realtime thread runs it.
    private nonisolated static func makeSourceNode(synth: ToneSynth, sampleRate: Double) -> AVAudioSourceNode {
        // Mono source; the mixer up/down-mixes to the output's real channel layout.
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        return AVAudioSourceNode(format: format) { _, _, frames, abl in
            let buffers = UnsafeMutableAudioBufferListPointer(abl)
            guard let first = buffers.first, let p = first.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            synth.render(p, frames: Int(frames))
            for b in buffers.dropFirst() { if let d = b.mData { memcpy(d, p, Int(frames) * MemoryLayout<Float>.size) } }
            return noErr
        }
    }

    private func tearDown() {
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        engine?.stop()
        engine = nil
        synth = nil
    }

    private func startEngine() -> Bool {
        tearDown()
        let engine = AVAudioEngine()
        #if os(macOS)
        _ = applyOutputDevice(uid: outputUID, to: engine)
        #endif
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let sampleRate = rate > 0 ? rate : 48000
        let synth = ToneSynth(sampleRate: sampleRate)
        let node = Self.makeSourceNode(synth: synth, sampleRate: sampleRate)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1))
        do { try engine.start() } catch {
            Self.log.error("reference tone engine failed to start: \(error.localizedDescription)")
            return false
        }
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Output route changed under us: drop the engine; the next tap rebuilds it on the new format.
                self.tearDown()
                self.setPlaying(false)
            }
        }
        self.engine = engine
        self.synth = synth
        return true
    }
}
