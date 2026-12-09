import Foundation
import Observation

/// Single source of truth for the UI: the project being edited, selection,
/// transport state and the bridge to the Rust engine. Edits made while playing
/// are pushed to the engine as a phase-preserving live update.
@MainActor
@Observable
public final class MetronomeStore {
    public var project: ProjectModel {
        didSet {
            guard project != oldValue else { return }
            projectDidChange()
        }
    }
    public var selectedSectionID: UUID?
    public var selectedLayerID: UUID?
    public var masterGain: Double = 0.8 {
        didSet { try? engine?.setMasterGain(gain: Float(masterGain)) }
    }
    public private(set) var isPlaying = false
    /// True (default): the metronome is held on the computer's clock, so it
    /// does not drift against other time references. False: it follows the
    /// audio interface's own sample clock (for recording through it).
    public var followsSystemClock: Bool = UserDefaults.standard.object(forKey: "followsSystemClock") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(followsSystemClock, forKey: "followsSystemClock")
            try? engine?.setClockDiscipline(on: followsSystemClock)
        }
    }
    /// Latest problem to show the user (invalid program, no audio device...).
    public private(set) var message: String?

    @ObservationIgnored private var engine: MetronomeEngine?
    @ObservationIgnored private var pushScheduled = false
    @ObservationIgnored private var saveScheduled = false
    @ObservationIgnored private var cachedSnapshot: TransportSnapshot?
    @ObservationIgnored private var cachedAt: TimeInterval = 0
    @ObservationIgnored private var sawEnginePlaying = false
    @ObservationIgnored private var playStartedAt: TimeInterval = 0
    @ObservationIgnored private var tapTimes: [TimeInterval] = []
    @ObservationIgnored private let saveURL: URL?

    public init(loadSaved: Bool = true) {
        let dir = try? FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("String Hub", isDirectory: true) // String Hub: own folder, never Polymeter's
        if let dir { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        saveURL = dir?.appendingPathComponent("metronome-project.json")

        if loadSaved, let url = saveURL, let data = try? Data(contentsOf: url),
           let p = try? JSONDecoder().decode(ProjectModel.self, from: data), !p.sections.isEmpty {
            project = p
        } else {
            project = .starter
        }
        selectedSectionID = project.sections.first?.id
        selectedLayerID = project.sections.first?.layers.first?.id
        do {
            engine = try MetronomeEngine()
            try? engine?.setClockDiscipline(on: followsSystemClock)
        } catch {
            message = "Salida de audio no disponible: \(error)"
        }
    }

    // MARK: Transport

    public var hasEngine: Bool { engine != nil }

    /// The engine itself, for the background animator (its `snapshot()` is
    /// thread-safe).
    public var engineHandle: MetronomeEngine? { engine }

    public func snapshot() -> TransportSnapshot? { engine?.snapshot() }

    /// The same snapshot for everything drawn in one display frame: several
    /// views animate from it, and asking the engine once is enough.
    public func frameSnapshot() -> TransportSnapshot? {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = cachedSnapshot, now - cachedAt < 0.002 { return cached }
        cachedSnapshot = engine?.snapshot()
        cachedAt = now
        return cachedSnapshot
    }

    /// Audio clock and device health, for the timing self-check.
    public func diagnostics() -> Diagnostics? { engine?.diagnostics() }

    /// Index of the section being heard right now (the selected one when
    /// stopped). The tempo readout edits the *selected* section, so the UI
    /// shows both when they differ.
    public private(set) var hearingSectionIndex: Int?
    /// Repeat and pass being heard (zero-based), updated a few times a second.
    public private(set) var hearingRepeat = 0
    public private(set) var hearingPass = 0
    /// Bars elapsed since play started, and whether the bar being heard is a
    /// silent one of the disappearing click.
    public private(set) var hearingBar = 0
    public private(set) var hearingSilent = false

    /// Called by the display on every frame while playing: keeps the UI's
    /// idea of the transport in line with the audio thread (a program that is
    /// not looping stops by itself).
    public func sync(with snap: TransportSnapshot) {
        guard isPlaying else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if snap.playing {
            sawEnginePlaying = true
            let idx = Int(snap.section)
            if hearingSectionIndex != idx, idx < project.sections.count { hearingSectionIndex = idx }
            // Assign only on change: every assignment redraws the display header.
            if hearingRepeat != Int(snap.repeat) { hearingRepeat = Int(snap.repeat) }
            if hearingPass != Int(snap.pass) { hearingPass = Int(snap.pass) }
            if hearingBar != Int(snap.bar) { hearingBar = Int(snap.bar) }
            if hearingSilent != snap.silent { hearingSilent = snap.silent }
        } else if sawEnginePlaying || now - playStartedAt > 1.0 {
            // The engine reached the end of the program (or never started).
            isPlaying = false
            hearingSectionIndex = nil
        }
    }

    public func play() {
        guard let engine else { return }
        do {
            try engine.play(program: project.spec)
            isPlaying = true
            sawEnginePlaying = false
            playStartedAt = ProcessInfo.processInfo.systemUptime
            hearingSectionIndex = 0
            hearingRepeat = 0
            hearingPass = 0
            hearingBar = 0
            hearingSilent = false
            message = nil
        } catch {
            message = describe(error)
        }
    }

    public func stop() {
        try? engine?.stop()
        isPlaying = false
        hearingSectionIndex = nil
        hearingSilent = false
    }

    public func toggle() { isPlaying ? stop() : play() }

    private func projectDidChange() {
        ensureSelection()
        if isPlaying { schedulePush() }
        scheduleSave()
    }

    private func schedulePush() {
        guard !pushScheduled else { return }
        pushScheduled = true
        Task { @MainActor in
            self.pushScheduled = false
            guard self.isPlaying, let engine = self.engine else { return }
            do {
                try engine.update(program: self.project.spec)
                self.message = nil
            } catch {
                self.message = self.describe(error)
            }
        }
    }

    private func describe(_ error: Error) -> String {
        if let e = error as? MetronomeError {
            switch e {
            case .InvalidProgram(let m): return "Cannot play: \(m)"
            case .Audio(let m): return "Audio: \(m)"
            }
        }
        return "\(error)"
    }

    // MARK: Selection

    private func ensureSelection() {
        if !project.sections.contains(where: { $0.id == selectedSectionID }) {
            selectedSectionID = project.sections.first?.id
        }
        if let s = selectedSection, !s.layers.contains(where: { $0.id == selectedLayerID }) {
            selectedLayerID = s.layers.first?.id
        }
    }

    public var selectedSectionIndex: Int? {
        project.sections.firstIndex { $0.id == selectedSectionID }
    }

    public var selectedSection: SectionModel? {
        selectedSectionIndex.map { project.sections[$0] }
    }

    // MARK: Editing helpers

    public func addSection() {
        var s = SectionModel(name: "Section \(project.sections.count + 1)")
        if let cur = selectedSection {
            s.tempo = cur.tempo
            s.bar = cur.bar
            s.layers = cur.layers.map { var l = $0; l.id = UUID(); return l }
        }
        let at = (selectedSectionIndex ?? project.sections.count - 1) + 1
        project.sections.insert(s, at: at)
        selectedSectionID = s.id
        selectedLayerID = s.layers.first?.id
    }

    public func removeSelectedSection() {
        guard project.sections.count > 1, let i = selectedSectionIndex else { return }
        project.sections.remove(at: i)
        ensureSelection()
    }

    public func moveSections(from: IndexSet, to: Int) {
        project.sections.move(fromOffsets: from, toOffset: to)
    }

    public func addLayer() {
        guard let si = selectedSectionIndex, project.sections[si].layers.count < 16 else { return }
        let n = project.sections[si].layers.count
        var l = LayerModel(name: "Layer \(n + 1)", pulses: project.sections[si].bar)
        l.colorIndex = n
        l.sound = n % 2 == 0 ? 0 : 2
        l.subSound = l.sound
        project.sections[si].layers.append(l)
        selectedLayerID = l.id
    }

    public func removeLayer(_ id: UUID) {
        guard let si = selectedSectionIndex, project.sections[si].layers.count > 1 else { return }
        project.sections[si].layers.removeAll { $0.id == id }
        ensureSelection()
    }

    /// Tempo of the selected section in whole BPM (ramps edit their start).
    public var bpm: Int {
        get { selectedSection?.tempo.startBPM ?? 120 }
        set {
            guard let i = selectedSectionIndex else { return }
            let v = clampBPM(newValue)
            switch project.sections[i].tempo {
            case .constant: project.sections[i].tempo = .constant(bpm: v)
            case .ramp(_, let to): project.sections[i].tempo = .ramp(from: v, to: to)
            }
        }
    }

    public func nudgeBPM(_ delta: Int) { bpm = bpm + delta }

    /// Tap tempo: average of recent intervals, rounded to a whole BPM; resets
    /// after a 2 s pause.
    public func tap(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if let last = tapTimes.last, time - last > 2 { tapTimes.removeAll() }
        tapTimes.append(time)
        tapTimes = Array(tapTimes.suffix(6))
        guard tapTimes.count >= 2 else { return }
        let intervals = zip(tapTimes.dropFirst(), tapTimes).map { $0 - $1 }
        let avg = intervals.reduce(0, +) / Double(intervals.count)
        if avg > 0 { bpm = Int((60 / avg).rounded()) }
    }

    public func moveSection(_ id: UUID, by offset: Int) {
        guard let i = project.sections.firstIndex(where: { $0.id == id }) else { return }
        let j = min(max(i + offset, 0), project.sections.count - 1)
        guard i != j else { return }
        project.sections.swapAt(i, j)
    }

    public func duplicateSection(_ id: UUID) {
        selectedSectionID = id
        addSection()
    }

    public func removeSection(_ id: UUID) {
        selectedSectionID = id
        removeSelectedSection()
    }

    // MARK: Persistence

    private func scheduleSave() {
        guard !saveScheduled, saveURL != nil else { return }
        saveScheduled = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            self.saveScheduled = false
            self.saveNow()
        }
    }

    public func saveNow() {
        guard let url = saveURL, let data = try? JSONEncoder().encode(project) else { return }
        try? data.write(to: url, options: .atomic)
    }

    public func resetProject() {
        stop()
        project = .starter
        selectedSectionID = project.sections.first?.id
        selectedLayerID = project.sections.first?.layers.first?.id
    }
}
