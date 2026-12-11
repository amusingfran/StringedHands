import AVFoundation
import Synchronization
import os

/// Owns AVAudioEngine, the tap -> ring buffer hand-off and the analysis queue.
/// Not main-actor bound: the tap closure must stay free of actor hops (see CLAUDE.md realtime rules).
/// `start`/`stop` are called from one thread (the main actor in practice).
final class AudioCapture: @unchecked Sendable {
    private(set) var engine = AVAudioEngine()
    /// Device UID the current engine was configured for (macOS); avoids rebuilding the engine (and a new
    /// CoreAudio aggregate device) on every restart.
    private var configuredUID: String?
    private static let log = Logger(subsystem: "Afinador.AudioCore", category: "capture")
    let levels = LevelProbe()
    private let mixCapacity = 4096
    private let mixScratch: UnsafeMutablePointer<Float>
    private let ring = SPSCRingBuffer(capacity: 1 << 16)
    /// -1 = mono mix of all channels, otherwise a 0-based channel index.
    private let channel = Atomic<Int>(-1)
    private let queue = DispatchQueue(label: "tuner.analysis", qos: .userInteractive)
    private let hopCapacity = 8192
    private let hop: UnsafeMutablePointer<Float>
    // Confined to `queue`.
    private var tracker: PitchTracker?
    private var timer: DispatchSourceTimer?
    private var lowestTarget = 70.0
    private var mains: Double?
    private var sampleRate = 48000.0
    /// Analysis hop: one pitch estimate per hop, sized for ~120 updates per second.
    private var hopSize = 400
    /// Display rate target for readings (Hz).
    static let updateRate = 120.0
    /// Preallocated channel-pointer table for the real-time sink (no per-callback allocation).
    private let maxChannels = 64
    private let channelPtrs: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    private var sink: AVAudioSinkNode?
    // Stringed Hands: recording from the same input (see app/Packages/ORIGIN.md). The sink copies the
    // selected channel (or the mono mix) into `recRing` while `recording` is on; `drain` writes it out.
    private let recRing = SPSCRingBuffer(capacity: 1 << 18)
    private let recording = Atomic<Bool>(false)
    private let recCapacity = 8192
    private let recScratch: UnsafeMutablePointer<Float>
    // Confined to `queue`.
    private var recFile: AVAudioFile?
    private var recFrames: Int64 = 0

    private(set) var isRunning = false
    /// Called on the analysis queue at most ~120 Hz with the latest smoothed frequency (nil = no pitch).
    var onReading: (@Sendable (Double?) -> Void)?

    init() {
        hop = .allocate(capacity: hopCapacity)
        mixScratch = .allocate(capacity: mixCapacity)
        channelPtrs = .allocate(capacity: maxChannels)
        channelPtrs.initialize(repeating: mixScratch, count: maxChannels)
        recScratch = .allocate(capacity: recCapacity)
    }
    deinit { hop.deallocate(); mixScratch.deallocate(); channelPtrs.deallocate(); recScratch.deallocate() }

    /// Start writing the input (same channel as the tuner) to a mono 32-bit float WAV at the device rate.
    func startRecording(to url: URL) throws {
        guard isRunning else {
            throw NSError(domain: "AudioCapture", code: 2, userInfo: [NSLocalizedDescriptionKey: "The input is not active"])
        }
        let rate = queue.sync { sampleRate }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        queue.sync {
            while recRing.read(into: recScratch, maxCount: recCapacity) > 0 {}
            recFile = file
            recFrames = 0
        }
        recording.store(true, ordering: .relaxed)
    }

    /// Stop recording; returns the seconds written.
    @discardableResult
    func stopRecording() -> Double {
        recording.store(false, ordering: .relaxed)
        return queue.sync {
            writeRecording()
            let secs = Double(recFrames) / sampleRate
            recFile = nil
            return secs
        }
    }

    var isRecording: Bool { recording.load(ordering: .relaxed) }

    /// Seconds written so far (approximate, for the on-screen counter).
    var recordedSeconds: Double { queue.sync { Double(recFrames) / sampleRate } }

    /// On `queue`: move recorded samples from the ring to the file.
    private func writeRecording() {
        guard let file = recFile else { return }
        while recRing.availableToRead > 0 {
            let n = recRing.read(into: recScratch, maxCount: recCapacity)
            guard n > 0, let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(n)) else { break }
            buf.frameLength = AVAudioFrameCount(n)
            buf.floatChannelData![0].update(from: recScratch, count: n)
            do { try file.write(from: buf) } catch { Self.log.error("recording write failed: \(error)"); recFile = nil; return }
            recFrames += Int64(n)
        }
    }

    /// Replaces the engine (after a media-services reset the old one is unusable).
    func rebuildEngine() { stop(); engine = AVAudioEngine(); configuredUID = nil }

    func setChannel(_ c: Int) { channel.store(c, ordering: .relaxed) }

    func setMains(_ f: Double?) {
        queue.async { [self] in
            mains = f
            tracker?.conditioner.setMainsFrequency(f)
        }
    }

    func setLowestTarget(_ f: Double) {
        queue.async { [self] in
            guard f != lowestTarget else { return }
            lowestTarget = f
            if tracker != nil { tracker = PitchTracker(sampleRate: sampleRate, lowestTargetFrequency: f, mainsFrequency: mains) }
        }
    }

    /// Full (re)configuration: stop -> remove tap -> select device -> reinstall tap with the new format -> rebuild tracker -> start.
    /// `inputUID` nil = system default. A device that vanished is logged and the default is used. Returns the sample rate.
    @discardableResult
    func start(lowestTarget f: Double, inputUID: String? = nil) throws -> Double {
        stop()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
        try? session.setPreferredIOBufferDuration(0.005) // small IO cycles -> low latency, smooth 120 Hz
        try session.setActive(true)
        if let inputUID {
            if let port = session.availableInputs?.first(where: { $0.uid == inputUID }) {
                do { try session.setPreferredInput(port) } catch { Self.log.error("setPreferredInput failed: \(error)") }
            } else { Self.log.error("input \(inputUID) not available") }
        }
        #elseif os(macOS)
        // A fresh engine avoids stale formats on the shared AUHAL, but only when the device actually changes.
        if inputUID != configuredUID { engine = AVAudioEngine(); configuredUID = inputUID }
        if let inputUID {
            let status = CoreAudioHAL.setDevice(on: engine.inputNode.audioUnit, uid: inputUID)
            if status != noErr { Self.log.error("set input device failed: \(status)") }
        }
        // Smaller IO cycles (256 frames ≈ 5 ms) so readings can reach the display at 120 Hz.
        if let unit = engine.inputNode.audioUnit {
            var frames: UInt32 = 256
            let st = AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0,
                                          &frames, UInt32(MemoryLayout<UInt32>.size))
            if st != noErr { Self.log.debug("buffer frame size not applied: \(st)") }
        }
        #endif
        let input = engine.inputNode
        // Hardware-side format: tap format must match the device's sample rate and channel count.
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "AudioCapture", code: 1, userInfo: [NSLocalizedDescriptionKey: "No audio input is available"])
        }
        queue.sync {
            sampleRate = format.sampleRate
            lowestTarget = f
            tracker = PitchTracker(sampleRate: format.sampleRate, lowestTargetFrequency: f, mainsFrequency: mains)
            hopSize = max(64, Int((format.sampleRate / Self.updateRate).rounded()))
            while ring.read(into: hop, maxCount: hopCapacity) > 0 {}
        }
        // Real-time sink: receives every IO cycle (a few ms) instead of the ~100 ms blocks a tap delivers.
        let sinkNode = AVAudioSinkNode { [self] _, frameCount, abl -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: abl))
            let chans = min(buffers.count, maxChannels)
            let n = Int(frameCount)
            guard chans > 0, n > 0 else { return noErr }
            for c in 0..<chans {
                guard let d = buffers[c].mData else { return noErr }
                channelPtrs[c] = d.assumingMemoryBound(to: Float.self)
            }
            let sel = channel.load(ordering: .relaxed)
            var peak: Float = 0, sumSq: Float = 0
            if recording.load(ordering: .relaxed) {
                if sel >= 0 && sel < chans { _ = recRing.write(channelPtrs[sel], count: n) }
                else if chans == 1 { _ = recRing.write(channelPtrs[0], count: n) }
                else { _ = recRing.writeMixed(channels: UnsafePointer(channelPtrs), channelCount: chans, count: n) }
            }
            if sel >= 0 && sel < chans {
                ring.write(channelPtrs[sel], count: n)
                LevelMath.accumulate(channelPtrs[sel], count: n, peak: &peak, sumSq: &sumSq)
            } else if chans == 1 {
                ring.write(channelPtrs[0], count: n)
                LevelMath.accumulate(channelPtrs[0], count: n, peak: &peak, sumSq: &sumSq)
            } else {
                ring.writeMixed(channels: UnsafePointer(channelPtrs), channelCount: chans, count: n)
                LevelMath.accumulateMix(channels: UnsafePointer(channelPtrs), channelCount: chans, count: n, scratch: mixScratch,
                                        scratchCapacity: mixCapacity, peak: &peak, sumSq: &sumSq)
            }
            levels.publish(peak: peak, rms: (sumSq / Float(n)).squareRoot())
            return noErr
        }
        engine.attach(sinkNode)
        engine.connect(input, to: sinkNode, format: format)
        sink = sinkNode
        engine.prepare()
        do { try engine.start() } catch { detachSink(); throw error }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .microseconds(Int(1_000_000 / Self.updateRate / 2)), leeway: .milliseconds(1))
        t.setEventHandler { [self] in drain() }
        queue.sync { timer = t }
        t.resume()
        isRunning = true
        return format.sampleRate
    }

    func stop() {
        guard isRunning else { return }
        if isRecording { stopRecording() }
        isRunning = false
        engine.stop()
        detachSink()
        queue.sync { timer?.cancel(); timer = nil; tracker = nil }
        #if os(macOS)
        // A stopped engine keeps its input AUHAL initialised, so the device stays claimed (a Bluetooth
        // headset stays in the call profile). Dropping the engine releases the device completely.
        engine.reset()
        engine = AVAudioEngine()
        configuredUID = nil
        #endif
    }

    private func detachSink() {
        if let sink { engine.disconnectNodeInput(sink); engine.detach(sink) }
        sink = nil
    }

    /// Runs on `queue` every half update period; analyses complete hops only, so the analysis rate is
    /// exactly sampleRate / hopSize (~120 Hz) regardless of the hardware IO buffer size.
    private func drain() {
        writeRecording()
        guard let tracker else { return }
        // If we fell far behind (e.g. app was suspended), skip to the most recent audio.
        while ring.availableToRead > hopCapacity * 2 {
            _ = ring.read(into: hop, maxCount: min(hopCapacity, ring.availableToRead - hopCapacity))
        }
        var reading: PitchReading?
        var any = false
        while ring.availableToRead >= hopSize {
            let n = ring.read(into: hop, maxCount: hopSize)
            any = true
            reading = tracker.process(UnsafeBufferPointer(start: hop, count: n))
        }
        if any { onReading?(reading?.frequency) }
    }
}
