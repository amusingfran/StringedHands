import AVFoundation
import Foundation
import Observation
import os

/// Launch -> listening interval for Instruments.
public enum StartupSignpost {
    private static let signposter = OSSignposter(subsystem: "Afinador.AudioCore", category: "startup")
    nonisolated(unsafe) private static var state: OSSignpostIntervalState?
    nonisolated(unsafe) private static var finished = false
    /// Call once at process start (main thread).
    public static func begin() { if state == nil { state = signposter.beginInterval("launch-to-listening") } }
    static func listening() {
        guard !finished else { return }
        finished = true
        if let state { signposter.endInterval("launch-to-listening", state) }
    }
}

/// Electrical mains frequency to notch out of the microphone signal.
public enum MainsHum: String, Sendable, CaseIterable {
    case off, hz50, hz60
    public var frequency: Double? { switch self { case .off: nil; case .hz50: 50; case .hz60: 60 } }

    /// 60 Hz mains regions (Americas, Japan east grid, Korea, Taiwan, Philippines, Saudi Arabia, ...); 50 Hz elsewhere.
    public static func defaultFor(region: String?) -> MainsHum {
        let sixty: Set<String> = ["US", "CA", "MX", "GT", "BZ", "SV", "HN", "NI", "CR", "PA", "CU", "DO", "HT", "JM", "BS",
                                  "BB", "TT", "PR", "CO", "VE", "EC", "PE", "BR", "GY", "SR", "SA", "KR", "TW", "PH", "JP"]
        return region.map { sixty.contains($0) ? .hz60 : .hz50 } ?? .hz50
    }
}

/// UI-facing tuner model: settings (persisted), tunings, permission and live session state.
@Observable
@MainActor
public final class TunerEngine {
    public enum Permission: Sendable { case undetermined, granted, denied }
    /// Why capture is halted without the user having asked to stop; reasons compose (capture resumes when none remain).
    public enum SuspendReason: Hashable, Sendable { case settings }
    public var isSuspended: Bool { !suspendReasons.isEmpty }

    enum Keys {
        static let mode = "tuner.mode", a4 = "tuner.a4", instrument = "tuner.instrument"
        static let tuningID = "tuner.tuningID", semitone = "tuner.semitoneOffset"
        static let songID = "tuner.songID", cents = "tuner.centsOffset", naming = "tuner.noteNaming", toneKind = "tone.kind"
        static let mainsHum = "tuner.mainsHum"
    }

    public private(set) var permission: Permission
    public private(set) var isRunning = false
    public private(set) var errorMessage: String?
    public private(set) var session: TunerSession
    public private(set) var customTunings: [Tuning]
    public private(set) var songs: [Song]
    /// Song chosen last; only "current" while the tuner still matches its settings.
    public private(set) var currentSongID: String?
    /// Called for every pitch frame while running (nil = no signal); used by the guided wizards.
    @ObservationIgnored public var readingTap: (@MainActor (Double?, TimeInterval) -> Void)?
    /// Extend the shared detector range while a trainer uses a lower tuning.
    public var trainerLowestFrequency: Double? {
        didSet { capture.setLowestTarget(analysisFloor) }
    }
    private var analysisFloor: Double {
        min(session.lowestTargetFrequency, trainerLowestFrequency ?? session.lowestTargetFrequency)
    }
    public let devices: AudioDeviceManager
    /// Meter state, refreshed ~30 Hz while running.
    public private(set) var level = LevelMeterState()

    public var mode: TunerMode { didSet { defaults.set(mode.rawValue, forKey: Keys.mode); settingsChanged(reset: false) } }
    public var a4: Double {
        didSet {
            let c = min(max((a4 * 10).rounded() / 10, TunerSession.a4Range.lowerBound), TunerSession.a4Range.upperBound)
            if c != a4 { a4 = c; return }
            defaults.set(a4, forKey: Keys.a4); settingsChanged(reset: true)
        }
    }
    public var instrument: Instrument {
        didSet {
            defaults.set(instrument.rawValue, forKey: Keys.instrument)
            if tuning.instrument != instrument { tuningID = Tuning.defaultTuning(for: instrument).id }
        }
    }
    public var tuningID: String {
        didSet {
            defaults.set(tuningID, forKey: Keys.tuningID)
            stringOffsets = []
            settingsChanged(reset: true)
        }
    }
    /// Per-string semitone shifts (not persisted; reset when the tuning changes).
    public private(set) var stringOffsets: [Int] = []
    public var semitoneOffset: Int {
        didSet {
            let c = min(max(semitoneOffset, TunerSession.semitoneRange.lowerBound), TunerSession.semitoneRange.upperBound)
            if c != semitoneOffset { semitoneOffset = c; return }
            defaults.set(semitoneOffset, forKey: Keys.semitone); settingsChanged(reset: true)
        }
    }
    public var centsOffset: Double {
        didSet {
            let c = min(max(centsOffset.rounded(), TunerSession.centsRange.lowerBound), TunerSession.centsRange.upperBound)
            if c != centsOffset { centsOffset = c; return }
            defaults.set(centsOffset, forKey: Keys.cents); settingsChanged(reset: true)
        }
    }
    public var naming: NoteNaming { didSet { defaults.set(naming.rawValue, forKey: Keys.naming) } }
    /// Mains hum notch filter setting (persisted).
    public var mainsHum: MainsHum {
        didSet { defaults.set(mainsHum.rawValue, forKey: Keys.mainsHum); capture.setMains(mainsHum.frequency) }
    }
    /// Reference tone timbre (persisted).
    public var toneKind: ToneKind {
        didSet { defaults.set(toneKind.rawValue, forKey: Keys.toneKind); referenceTone.kind = toneKind }
    }
    public let referenceTone = ReferenceTonePlayer()
    @ObservationIgnored private var muteGate = AnalysisMuteGate()

    private let defaults: UserDefaults
    private var store: TuningStore
    private var songStore: SongStore
    private let capture = AudioCapture()
    private var wantsRunning = false
    private var suspendReasons: Set<SuspendReason> = []
    private var observers: [any NSObjectProtocol] = []
    private let debouncer = Debouncer(delay: 0.2)
    private var levelTask: Task<Void, Never>?
    private static let log = Logger(subsystem: "Afinador.AudioCore", category: "engine")

    public init(defaults: UserDefaults = .standard, storeURL: URL? = nil, deviceProvider: (any AudioDeviceProvider)? = nil) {
        self.defaults = defaults
        devices = AudioDeviceManager(provider: deviceProvider ?? makeSystemDeviceProvider(), defaults: defaults)
        let store = TuningStore(url: storeURL)
        self.store = store
        customTunings = store.custom
        let songStore = SongStore(url: storeURL.map { $0.deletingLastPathComponent().appending(path: "songs.json") })
        self.songStore = songStore
        songs = songStore.songs
        currentSongID = defaults.string(forKey: Keys.songID)
        mode = defaults.string(forKey: Keys.mode).flatMap(TunerMode.init) ?? .preset
        let storedA4 = defaults.object(forKey: Keys.a4) as? Double ?? 440
        a4 = min(max(storedA4, TunerSession.a4Range.lowerBound), TunerSession.a4Range.upperBound)
        let inst = defaults.string(forKey: Keys.instrument).flatMap(Instrument.init) ?? .guitar6
        instrument = inst
        tuningID = defaults.string(forKey: Keys.tuningID) ?? Tuning.defaultTuning(for: inst).id
        semitoneOffset = min(max(defaults.integer(forKey: Keys.semitone), -12), 12)
        centsOffset = min(max(defaults.double(forKey: Keys.cents), -50), 50)
        naming = defaults.string(forKey: Keys.naming).flatMap(NoteNaming.init) ?? .anglo
        toneKind = defaults.string(forKey: Keys.toneKind).flatMap(ToneKind.init) ?? .pluck
        mainsHum = defaults.string(forKey: Keys.mainsHum).flatMap(MainsHum.init)
            ?? MainsHum.defaultFor(region: Locale.current.region?.identifier)
        permission = Self.currentPermission()
        session = TunerSession()
        referenceTone.kind = toneKind
        referenceTone.onPlayingChange = { [weak self] playing in
            guard let self else { return }
            if playing { muteGate.toneStarted(); session.clearLive() } else { muteGate.toneEnded(now: ProcessInfo.processInfo.systemUptime) }
        }
        if !store.all.contains(where: { $0.id == tuningID }) { tuningID = Tuning.defaultTuning(for: instrument).id }
        syncSession(reset: false)
        capture.onReading = { [weak self] f in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ingest(f) } }
        }
        capture.setChannel(devices.channel)
        capture.setMains(mainsHum.frequency)
        devices.onChange = { [weak self] change in
            guard let self else { return }
            switch change {
            case .input: scheduleReconfigure()
            case .channel: capture.setChannel(devices.channel)
            }
        }
        observeSystemEvents()
    }

    // MARK: Tunings

    public var tunings: [Tuning] { Tuning.factory + customTunings }
    public var availableTunings: [Tuning] { tunings.filter { $0.instrument == instrument } }
    public var tuning: Tuning {
        tunings.first { $0.id == tuningID } ?? Tuning.defaultTuning(for: instrument)
    }

    public func saveCustomTuning(_ t: Tuning) throws {
        var t = t; t.isFactory = false
        try store.save(t)
        customTunings = store.custom
        if t.id == tuningID { settingsChanged(reset: true) }
    }

    public func deleteCustomTuning(id: String) throws {
        try store.delete(id: id)
        customTunings = store.custom
        if tuningID == id { tuningID = Tuning.defaultTuning(for: instrument).id }
    }

    // MARK: Songs

    /// The chosen song, while tuning, offsets and A4 still match it.
    public var currentSong: Song? {
        guard let id = currentSongID, let s = songs.first(where: { $0.id == id }),
              s.tuningID == tuningID, s.semitoneOffset == semitoneOffset, s.centsOffset == centsOffset,
              s.a4.map({ $0 == a4 }) ?? true else { return nil }
        return s
    }

    public func saveSong(_ song: Song) throws {
        try songStore.save(song)
        songs = songStore.songs
    }

    public func deleteSong(id: String) throws {
        try songStore.delete(id: id)
        songs = songStore.songs
        if currentSongID == id { currentSongID = nil; defaults.removeObject(forKey: Keys.songID) }
    }

    public func moveSongs(from: IndexSet, to: Int) throws {
        try songStore.move(from: from, to: to)
        songs = songStore.songs
    }

    /// Applies the song's tuning, transposition and optional A4.
    public func apply(song: Song) {
        if let t = tunings.first(where: { $0.id == song.tuningID }) {
            if instrument != t.instrument { instrument = t.instrument }
            tuningID = t.id
        }
        semitoneOffset = song.semitoneOffset
        centsOffset = song.centsOffset
        if let a = song.a4 { a4 = a }
        currentSongID = song.id
        defaults.set(song.id, forKey: Keys.songID)
    }

    // MARK: Export / import

    /// Preference keys that travel in a backup (UI keys live in other modules, so the app passes them in).
    public static let preferenceKeys = [Keys.mode, Keys.a4, Keys.instrument, Keys.tuningID, Keys.semitone,
                                        Keys.cents, Keys.naming, Keys.toneKind]

    public func makeBackup(extraPreferenceKeys: [String] = []) -> Backup {
        var prefs: [String: PrefValue] = [:]
        for k in Self.preferenceKeys + extraPreferenceKeys {
            if let v = PrefValue(any: defaults.object(forKey: k)) { prefs[k] = v }
        }
        return Backup(customTunings: customTunings, songs: songs, preferences: prefs)
    }

    /// Merges a backup: tunings and songs with an id already present are skipped; preferences are applied.
    @discardableResult
    public func importBackup(_ backup: Backup, applyPreferences: Bool = true) throws -> ImportSummary {
        var summary = ImportSummary()
        for t in backup.customTunings where !tunings.contains(where: { $0.id == t.id }) {
            try saveCustomTuning(t); summary.tuningsAdded += 1
        }
        summary.songsAdded = try songStore.merge(backup.songs)
        songs = songStore.songs
        if applyPreferences {
            for (k, v) in backup.preferences {
                defaults.set(v.anyValue, forKey: k); summary.preferencesApplied += 1
            }
            reloadFromDefaults()
        }
        return summary
    }

    private func reloadFromDefaults() {
        if let m = defaults.string(forKey: Keys.mode).flatMap(TunerMode.init) { mode = m }
        if let n = defaults.string(forKey: Keys.naming).flatMap(NoteNaming.init) { naming = n }
        if let k = defaults.string(forKey: Keys.toneKind).flatMap(ToneKind.init) { toneKind = k }
        if let i = defaults.string(forKey: Keys.instrument).flatMap(Instrument.init), instrument != i { instrument = i }
        if let t = defaults.string(forKey: Keys.tuningID), tunings.contains(where: { $0.id == t }) { tuningID = t }
        if let a = defaults.object(forKey: Keys.a4) as? Double { a4 = a }
        semitoneOffset = defaults.integer(forKey: Keys.semitone)
        centsOffset = defaults.double(forKey: Keys.cents)
    }

    // MARK: Session

    public var noteName: String? {
        session.noteIndex.map { NoteMapper.name(noteIndex: $0, naming: naming) }
    }

    public func toggleLock(string index: Int) {
        session.lockedString = session.lockedString == index ? nil : index
    }

    // MARK: Interaction helpers (keyboard, menu, accessibility)

    /// Moves the string lock one step (wraps). Starts from the detected string when nothing is locked.
    public func selectAdjacentString(_ step: Int) {
        let n = session.tuning.strings.count
        guard mode == .preset, n > 0 else { return }
        let base = session.lockedString ?? session.detectedString ?? (step > 0 ? -1 : n)
        session.lockedString = ((base + step) % n + n) % n
    }

    /// Locks the current (detected) string, or unlocks when already locked.
    public func toggleCurrentLock() {
        guard mode == .preset else { return }
        if session.lockedString != nil { session.lockedString = nil }
        else if let d = session.detectedString { session.lockedString = d }
    }

    public func transpose(by delta: Int) { semitoneOffset += delta }

    /// Raises/lowers one string by `delta` semitones (clamped to +-12).
    public func transposeString(_ index: Int, by delta: Int) {
        let n = tuning.strings.count
        guard (0..<n).contains(index) else { return }
        var o = stringOffsets
        if o.count != n { o = Array(repeating: 0, count: n) }
        o[index] = min(max(o[index] + delta, TunerSession.stringOffsetRange.lowerBound), TunerSession.stringOffsetRange.upperBound)
        stringOffsets = o.allSatisfy { $0 == 0 } ? [] : o
        settingsChanged(reset: false)
    }

    public func toggleMode() { mode = mode == .chromatic ? .preset : .chromatic }

    /// Frequency of the reference tone: locked/active string (preset) or the nearest note (chromatic).
    public var referenceFrequency: Double {
        if mode == .preset, !session.tuning.strings.isEmpty {
            let i = session.lockedString ?? session.detectedString ?? 0
            let t = session.targetFrequencies
            return t.indices.contains(i) ? t[i] : a4
        }
        if let f = session.frequency, let r = NoteMapper.reading(frequency: f, a4: a4) {
            return NoteMapper.frequency(midi: r.midi, a4: a4)
        }
        return a4
    }

    public func toggleReferenceTone() {
        if referenceTone.isPlaying { referenceTone.stop() } else {
            referenceTone.outputUID = devices.savedOutputUID
            referenceTone.play(frequency: referenceFrequency)
        }
    }

    func ingest(_ f: Double?) {
        guard isRunning else { return }
        if muteGate.isMuted(now: ProcessInfo.processInfo.systemUptime) { return }
        let now = ProcessInfo.processInfo.systemUptime
        session.update(frequency: f, now: now)
        readingTap?(f, now)
    }

    private func settingsChanged(reset: Bool) { syncSession(reset: reset) }

    private func syncSession(reset: Bool) {
        session.mode = mode
        session.a4 = a4
        session.tuning = tuning
        session.semitoneOffset = semitoneOffset
        session.centsOffset = centsOffset
        session.stringOffsets = stringOffsets
        if reset { session.resetProgress() }
        capture.setLowestTarget(analysisFloor)
    }

    // MARK: Permission and lifecycle

    private static func currentPermission() -> Permission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .granted
        case .denied: .denied
        default: .undetermined
        }
    }

    public func requestPermissionIfNeeded() async {
        permission = Self.currentPermission()
        if permission == .undetermined {
            permission = await AVAudioApplication.requestRecordPermission() ? .granted : .denied
        }
    }

    /// Requests permission if needed, then starts listening.
    public func start() async {
        wantsRunning = true
        await requestPermissionIfNeeded()
        guard wantsRunning, permission == .granted, !isRunning, !isSuspended else { return }
        startCapture()
    }

    /// Halts capture, analysis and the reference tone, and clears readings. Keeps the user's intent to listen,
    /// so `resume(_:)` restores the same device/channel/mode. Idempotent per reason.
    public func suspend(_ reason: SuspendReason) {
        guard suspendReasons.insert(reason).inserted, suspendReasons.count == 1 else { return }
        referenceTone.stop()
        debouncer.cancelPending()
        capture.stop()
        stopLevelUpdates()
        isRunning = false
        session.clearLive()
    }

    /// Drops one reason; when none remain and listening was wanted, restarts with the current settings.
    public func resume(_ reason: SuspendReason) {
        guard suspendReasons.remove(reason) != nil, suspendReasons.isEmpty else { return }
        reconfigure()
    }

    // MARK: Recording (Stringed Hands)

    /// True while the input is being written to a file.
    public private(set) var isRecording = false
    /// The capture was started only for recording (the tuner was not listening).
    private var recordingOwnsCapture = false

    /// Record the tuner's input (same device and channel) to `url` (mono WAV, 32-bit float).
    public func startRecording(to url: URL) async throws {
        if !isRunning {
            recordingOwnsCapture = !wantsRunning
            await start()
        }
        guard isRunning else {
            throw NSError(domain: "TunerEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: errorMessage ?? "No permission to use the microphone"])
        }
        try capture.startRecording(to: url)
        isRecording = true
    }

    /// Stop recording; returns its length in seconds.
    @discardableResult
    public func stopRecording() -> Double {
        guard isRecording else { return 0 }
        let secs = capture.stopRecording()
        isRecording = false
        if recordingOwnsCapture { recordingOwnsCapture = false; stop() }
        return secs
    }

    public var recordedSeconds: Double { isRecording ? capture.recordedSeconds : 0 }

    /// Listening only for the recorder, not for the tuner display.
    public var isListeningForTuner: Bool { isRunning && !recordingOwnsCapture }

    /// The tuner display wants readings (e.g. its popover opened while recording).
    public func adoptCapture() { recordingOwnsCapture = false; wantsRunning = true }

    /// No display needs the input any more: stop, or keep running only for the recording.
    public func releaseCapture() {
        if isRecording { recordingOwnsCapture = true; wantsRunning = false } else { stop() }
    }

    public func stop() {
        if isRecording { isRecording = false; _ = capture.stopRecording() }
        recordingOwnsCapture = false
        wantsRunning = false
        debouncer.cancelPending()
        capture.stop()
        stopLevelUpdates()
        isRunning = false
        session.clearLive()
    }

    private func startCapture() {
        do {
            capture.setChannel(devices.channel)
            try capture.start(lowestTarget: analysisFloor, inputUID: devices.inputUIDToApply)
            isRunning = true
            StartupSignpost.listening()
            errorMessage = nil
            startLevelUpdates()
        } catch {
            Self.log.error("start failed: \(error.localizedDescription)")
            isRunning = false
            stopLevelUpdates()
            errorMessage = error.localizedDescription
        }
    }

    /// Single reconfiguration path: stop -> remove tap -> set device -> reinstall tap -> rebuild tracker -> start.
    /// Idempotent; safe to call repeatedly.
    public func reconfigure() {
        devices.refresh(notify: false)
        guard wantsRunning, permission == .granted, !isSuspended else { return }
        capture.stop()
        stopLevelUpdates()
        isRunning = false
        session.clearLive()
        startCapture()
    }

    /// Debounced (~200 ms) entry point for hot-plug and route-change callbacks.
    func scheduleReconfigure() { debouncer.call { [weak self] in self?.reconfigure() } }

    private func startLevelUpdates() {
        levelTask?.cancel()
        level.reset()
        levelTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self, !Task.isCancelled else { return }
                let l = capture.levels.take()
                level.update(peak: l.peak, rms: l.rms, now: ProcessInfo.processInfo.systemUptime, gateOpen: session.frequency != nil)
            }
        }
    }

    private func stopLevelUpdates() {
        levelTask?.cancel()
        levelTask = nil
        level.reset()
    }

    private func observeSystemEvents() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] note in
            let sender = (note.object as? AVAudioEngine).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                // Ignore other engines (reference tone, UI sounds) and changes our engine survived;
                // restarting on every notification creates a feedback loop (each start posts one).
                guard let self, sender == ObjectIdentifier(self.capture.engine), !self.capture.engine.isRunning else { return }
                self.scheduleReconfigure()
            }
        })
        #if os(iOS)
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                guard let self, let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                if type == .began { self.capture.stop(); self.stopLevelUpdates(); self.isRunning = false } else { self.scheduleReconfigure() }
            }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.capture.rebuildEngine()
                self?.scheduleReconfigure()
            }
        })
        #endif
    }
}
