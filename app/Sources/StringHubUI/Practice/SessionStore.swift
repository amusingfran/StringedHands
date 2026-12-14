import AppKit
import AVFoundation
import AudioCore
import Foundation
import MetronomeKit
import Observation
import StringHubKit

/// The practice session around everything else: the clock (guided blocks or free practice), the
/// journal, the end-of-block card, the break reminder and focus mode. Owns the metronome, tuner and
/// recorder so the session bar can show them from anywhere.
///
/// Zero CPU when idle: the 1 Hz timer exists only while a session runs.
@MainActor
@Observable
public final class SessionStore {
    public let hub: HubStore
    public let metronome: MetronomeStore
    public let tuner: TunerEngine

    public private(set) var dataFolder: URL
    public private(set) var journal: JournalStore
    public private(set) var view: SessionView?
    public var card: BlockCard?
    /// Fifty minutes of running practice reached; shown once nothing is sounding.
    public private(set) var breakDue = false
    public var focus = false
    public var showRoutine = false
    /// Home asks the session bar to open a tool's popover ("metronome", "tuner", "recorder").
    public var requestedTool: String?
    /// Bumped whenever the journal files change from here (the notebook reloads).
    public private(set) var journalVersion = 0
    public private(set) var takes: [Take] = []
    public var message: String?
    /// Lets the page in front take an action first; returns true when it handled it.
    @ObservationIgnored public var actionOverride: ((HubAction) -> Bool)?

    @ObservationIgnored private var session: PracticeSession?
    @ObservationIgnored private var timer: Timer?
    /// Free mode: what the current block is about, and the best tempo used in it.
    @ObservationIgnored private var blockResource: String?
    @ObservationIgnored private var blockBPM: Int?
    @ObservationIgnored private var recordingStarted: Date?
    @ObservationIgnored var closedForFocus: [URL] = []
    /// Guided sessions: called with the block index when a block starts (the library opens its resource).
    @ObservationIgnored public var onBlockStart: ((Int) -> Void)?
    /// What the centre column shows, when it is not the tab player (a method page, a video).
    @ObservationIgnored public var openResourceName: (() -> String?)?
    @ObservationIgnored private var lastBlockIndex: Int?
    /// The tempo the current routine block asks for (the card proposes it when nothing faster was played).
    @ObservationIgnored public var blockTargetBPM: Int?
    @ObservationIgnored var enteredFullScreen = false

    /// A recording in `Recordings/`. Everything it knows lives in the file name
    /// ("2026-12-08 14.05.10 · Resource · 120 bpm.wav"), so takes survive restarts and Finder renames.
    public struct Take: Identifiable, Hashable {
        public var id: URL { url }
        public let url: URL
        public let seconds: Double
        public let at: Date
        public let resource: String?
        public let bpm: Int?
    }

    public struct BlockCard: Equatable {
        public var title: String
        public var resource: String?
        public var minutes: Int
        public var bpm: Int
        public var rating: Int?
        public var note: String = ""
        /// Set once the user touches the card: the 10 s countdown stops.
        public var engaged = false
        public var shownAt = Date()
    }

    public static let dataFolderKey = "dataFolder"

    public static var defaultDataFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Guitar", isDirectory: true)
    }

    /// False in previews and renders: nothing opens the microphone.
    @ObservationIgnored public let audioEnabled: Bool

    public init(hub: HubStore, audio: Bool = true) {
        self.hub = hub
        audioEnabled = audio
        let saved = UserDefaults.standard.string(forKey: Self.dataFolderKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
        let folder = saved ?? Self.defaultDataFolder
        dataFolder = folder
        journal = JournalStore(root: folder.path)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("String Hub", isDirectory: true)
        let projectExisted = FileManager.default.fileExists(atPath: support.appendingPathComponent("metronome-project.json").path)
        metronome = MetronomeStore(loadSaved: true)
        if !projectExisted {
            // The Hub's metronome starts as a plain 4/4 click, not Polymeter's 3-against-4 demo.
            metronome.project = ProjectModel(name: "Metronome", sections: [SectionModel(name: "Base", tempo: .constant(bpm: 100), bar: 4, layers: [LayerModel(name: "Pulse", pulses: 4)])])
        }
        tuner = TunerEngine(storeURL: support.appendingPathComponent("tunings.json"))
        hub.onPlay = { [weak self] in self?.somethingStarted(bpm: nil) }
        if audio { watchActivity() }
        loadTakes()
    }

    // MARK: Data folder

    public func setDataFolder(_ url: URL) {
        dataFolder = url
        UserDefaults.standard.set(url.path, forKey: Self.dataFolderKey)
        journal = JournalStore(root: url.path)
        journalVersion &+= 1
        loadTakes()
    }

    public var today: String { Self.dayFormatter.string(from: Date()) }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    // MARK: Session clock

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    public var isActive: Bool { session != nil && view?.finished == false }
    public var isRunning: Bool { view?.running == true }

    /// Something sounds or records: the break notice waits for this to be false.
    public var anythingSounding: Bool { hub.isPlaying || metronome.isPlaying || tuner.isRecording }

    /// The name the journal uses for what is open now.
    public var currentResource: String? {
        if let r = openResourceName?() { return r }
        if let t = hub.info?.title, !t.isEmpty { return t }
        return hub.fileURL?.deletingPathExtension().lastPathComponent
    }

    public func startFree() {
        session = PracticeSession.free(now: now)
        blockResource = currentResource
        blockBPM = nil
        breakDue = false
        refresh()
    }

    public func startGuided(_ blocks: [BlockSpec]) {
        if session != nil { endSession() }
        session = PracticeSession.guided(blocks: blocks, now: now)
        blockResource = blocks.first?.resource ?? currentResource
        blockBPM = nil
        breakDue = false
        lastBlockIndex = nil
        blockTargetBPM = nil
        refresh()
    }

    /// The song or the metronome started: start a free session if none is running.
    func somethingStarted(bpm: Int?) {
        markActivity()
        if let bpm { blockBPM = max(blockBPM ?? 0, bpm) }
        if session == nil || view?.finished == true {
            startFree()
        } else if !isRunning && card == nil {
            session?.resume(now: now)
            refresh()
        }
        followResource(bpm: bpm)
        if hub.isPlaying, let t = hub.info?.tempoBpm {
            blockBPM = max(blockBPM ?? 0, Int((t * hub.speed).rounded()))
        }
    }

    /// Free practice moved to another resource: close the previous block in the journal.
    private func followResource(bpm: Int? = nil) {
        guard let r = currentResource, view?.guided == false, view?.finished == false, r != blockResource else { return }
        logFreeBlock()
        _ = session?.next(now: now)
        blockResource = r
        blockBPM = bpm
        refresh()
    }

    /// A video started playing: like the song or the metronome, it starts free practice.
    public func videoStarted() { somethingStarted(bpm: nil) }

    /// The library opened something else in the centre column.
    public func resourceOpened() { followResource() }

    public func togglePause() {
        markActivity()
        idlePaused = false
        guard let s = session else { startFree(); return }
        if isRunning { s.pause(now: now) } else { s.resume(now: now) }
        refresh()
    }

    /// Guided: open the end-of-block card now. Free: close the current block in the journal.
    public func skip() {
        guard let s = session, let v = view else { return }
        if v.guided {
            s.pause(now: now)
            showCard(for: v)
        } else {
            logFreeBlock()
            _ = s.next(now: now)
            blockResource = currentResource
            blockBPM = nil
        }
        refresh()
    }

    public func endSession() {
        guard let s = session else { return }
        if view?.guided == false { logFreeBlock() }
        s.pause(now: now)
        session = nil
        view = nil
        card = nil
        idlePaused = false
        stopTimer()
    }

    // MARK: Idle (free practice)

    public static let idleMinutesKey = "idlePauseMinutes"
    /// Minutes without sound or input before free practice pauses itself; 0 = never.
    public static var idleMinutes: Int {
        UserDefaults.standard.object(forKey: idleMinutesKey) as? Int ?? 5
    }

    /// Free practice paused itself; the idle stretch was taken back out of the clock.
    public private(set) var idlePaused = false
    /// The video page reports its player state here (it counts as practice, like the song).
    public var isVideoPlaying = false { didSet { if isVideoPlaying { markActivity() } } }
    @ObservationIgnored private var lastActivity = ProcessInfo.processInfo.systemUptime
    @ObservationIgnored private var activityMonitor: Any?

    private func markActivity() { lastActivity = now }

    /// Keys, clicks and scrolls in the app count as practice; they also wake an idle-paused session.
    private func watchActivity() {
        activityMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] e in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.markActivity()
                if self.idlePaused, let s = self.session, self.card == nil {
                    self.idlePaused = false
                    s.resume(now: self.now)
                    self.refresh()
                }
            }
            return e
        }
    }

    /// Pauses free practice after the chosen idle minutes. True when it paused.
    private func checkIdle(_ s: PracticeSession) -> Bool {
        if anythingSounding || isVideoPlaying { markActivity(); return false }
        let limit = Double(Self.idleMinutes) * 60
        guard limit > 0, view?.guided == false, isRunning else { return false }
        let idle = now - lastActivity
        guard idle >= limit else { return false }
        s.pauseIdle(now: now, idle: idle)
        idlePaused = true
        refresh()
        return true
    }

    private func tick() {
        guard let s = session else { return }
        if checkIdle(s) { return }
        for e in s.tick(now: now) {
            switch e {
            case .blockEnded:
                if let v = view { showCard(for: s.view(now: now).withTitle(v.title)) }
                NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                     userInfo: [.announcement: "Block finished: \(view?.title ?? "")", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            case .sessionEnded:
                break
            case .breakDue:
                breakDue = true
            }
        }
        refresh()
    }

    private func refresh() {
        view = session?.view(now: now)
        if let v = view, v.guided, !v.finished, Int(v.index) != lastBlockIndex {
            lastBlockIndex = Int(v.index)
            onBlockStart?(Int(v.index))
        }
        if view?.running == true { startTimer() } else { stopTimer() }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: End-of-block card (guided)

    private func showCard(for v: SessionView) {
        let bpm = blockBPM ?? blockTargetBPM ?? (metronome.isPlaying ? metronome.bpm : hub.info.map { Int(($0.tempoBpm * hub.speed).rounded()) } ?? metronome.bpm)
        card = BlockCard(title: v.title, resource: v.resource ?? blockResource, minutes: max(1, Int((v.blockElapsed / 60).rounded())), bpm: bpm)
    }

    /// Save the card to the journal and go on (`repeatMinutes` > 0 keeps the block running longer).
    public func closeCard(repeatMinutes: Double = 0) {
        guard let c = card, let s = session else { return }
        card = nil
        if repeatMinutes <= 0 { blockTargetBPM = nil }
        let entry = JournalEntry(time: Self.timeFormatter.string(from: Date()), resource: c.resource ?? c.title, minutes: UInt32(c.minutes),
                                 bpm: UInt32(clamping: c.bpm), rating: c.rating.map { UInt8($0) }, note: c.note.isEmpty ? nil : c.note)
        write { _ = try $0.append(date: today, entry: entry) }
        if !c.note.isEmpty {
            write { _ = try $0.addReminder(text: c.note, resource: c.resource ?? c.title, date: today) }
        }
        if repeatMinutes > 0 {
            s.extend(minutes: repeatMinutes, now: now)
        } else {
            _ = s.next(now: now)
            blockResource = s.view(now: now).resource ?? currentResource
        }
        blockBPM = nil
        refresh()
    }

    // MARK: Free-mode journal lines

    private func logFreeBlock() {
        guard let v = view, !v.guided, v.blockElapsed >= 60 else { return }
        let entry = JournalEntry(time: Self.timeFormatter.string(from: Date()), resource: blockResource ?? "Practice",
                                 minutes: UInt32((v.blockElapsed / 60).rounded()), bpm: blockBPM.map { UInt32($0) }, rating: nil, note: nil)
        write { _ = try $0.append(date: today, entry: entry) }
    }

    /// Runs a journal write and bumps `journalVersion` so views reload; errors become a message.
    func write(_ f: (JournalStore) throws -> Void) {
        do {
            try f(journal)
            journalVersion &+= 1
        } catch {
            message = "Could not write to the journal (\(dataFolder.path)): \(error)"
        }
    }

    // MARK: Break

    public func takeBreak() {
        breakDue = false
        session?.breakTaken(now: now)
        session?.pause(now: now)
        if hub.isPlaying { hub.pause() }
        if metronome.isPlaying { metronome.stop() }
        refresh()
    }

    public func postponeBreak() {
        breakDue = false
        session?.breakTaken(now: now)
    }

    // MARK: Metronome

    public func toggleMetronome() {
        if metronome.isPlaying {
            metronome.stop()
        } else {
            metronome.play()
            somethingStarted(bpm: metronome.bpm)
        }
    }

    // MARK: Input (tuner, recorder meter, Settings › Audio share one capture)

    @ObservationIgnored private var inputUsers = Set<String>()

    public func acquireInput(_ who: String) {
        guard audioEnabled else { return }
        inputUsers.insert(who)
        if tuner.isRecording { tuner.adoptCapture() } else { Task { await tuner.start() } }
    }

    public func releaseInput(_ who: String) {
        inputUsers.remove(who)
        if inputUsers.isEmpty { tuner.releaseCapture() }
    }

    // MARK: Recorder

    public func toggleRecording() {
        if tuner.isRecording { stopRecording() } else { startRecording() }
    }

    public func startRecording() {
        let dir = recordingsFolder
        let url = dir.appendingPathComponent(Self.takeName(at: Date(), resource: currentResource, bpm: nil))
        markActivity()
        Task {
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try await tuner.startRecording(to: url)
                recordingStarted = Date()
                recordingURL = url
                recordingResource = currentResource
                somethingStarted(bpm: nil)
            } catch {
                message = "Could not start recording: \(error.localizedDescription). Check the input in Settings › Audio."
            }
        }
    }

    @ObservationIgnored private var recordingURL: URL?
    @ObservationIgnored private var recordingResource: String?

    public var recordingsFolder: URL { dataFolder.appendingPathComponent("Recordings", isDirectory: true) }

    /// The tempo the take was played at: what sounds now, else the best tempo of the block.
    private var currentBPM: Int? {
        if metronome.isPlaying { return metronome.bpm }
        if hub.isPlaying, let t = hub.info?.tempoBpm { return Int((t * hub.speed).rounded()) }
        return blockBPM
    }

    public func stopRecording() {
        let secs = tuner.stopRecording()
        // The microphone is released as soon as nothing needs it (a Bluetooth headset leaves the call profile).
        if !inputUsers.isEmpty { Task { await tuner.start() } }
        if let url = recordingURL, let started = recordingStarted, secs > 0 {
            var final = url
            if let bpm = currentBPM {
                let named = url.deletingLastPathComponent().appendingPathComponent(Self.takeName(at: started, resource: recordingResource, bpm: bpm))
                if (try? FileManager.default.moveItem(at: url, to: named)) != nil { final = named }
            }
            takes.insert(Take(url: final, seconds: secs, at: started, resource: recordingResource, bpm: currentBPM), at: 0)
        } else if let url = recordingURL {
            // No audio arrived (permission pending, device gone): leave no empty WAV behind.
            try? FileManager.default.removeItem(at: url)
            message = "Nothing was recorded. Check that Stringed Hands may use the microphone (System Settings › Privacy & Security › Microphone) and the input in Settings › Audio."
        }
        recordingURL = nil
        recordingStarted = nil
        recordingResource = nil
    }

    nonisolated(unsafe) static let takeStamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()

    static func takeName(at: Date, resource: String?, bpm: Int?) -> String {
        var parts = [takeStamp.string(from: at)]
        if let r = resource, !r.isEmpty { parts.append(r.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")) }
        if let bpm { parts.append("\(bpm) bpm") }
        return parts.joined(separator: " · ") + ".wav"
    }

    /// Reads a take's date, resource and tempo back from its file name (nil if it is not ours).
    nonisolated static func parseTake(_ name: String) -> (at: Date, resource: String?, bpm: Int?)? {
        let stem = (name as NSString).deletingPathExtension
        guard stem.count >= 19, let at = takeStamp.date(from: String(stem.prefix(19))) else { return nil }
        var rest = stem.dropFirst(19).components(separatedBy: " · ").filter { !$0.isEmpty }
        var bpm: Int?
        if let last = rest.last, last.hasSuffix(" bpm"), let n = Int(last.dropLast(4)) { bpm = n; rest.removeLast() }
        return (at, rest.isEmpty ? nil : rest.joined(separator: " · "), bpm)
    }

    /// Takes on disk, newest first. Durations come from the WAV headers (no audio is read).
    public func loadTakes() {
        let dir = recordingsFolder
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        takes = urls.filter { $0.pathExtension.lowercased() == "wav" }.compactMap { u in
            guard let p = Self.parseTake(u.lastPathComponent) else { return nil }
            let secs = (try? AVAudioFile(forReading: u)).map { Double($0.length) / $0.fileFormat.sampleRate } ?? 0
            return Take(url: u, seconds: secs, at: p.at, resource: p.resource, bpm: p.bpm)
        }
        .sorted { $0.at > $1.at }
    }

    /// Moves a take to the Trash (recoverable from Finder).
    public func trash(_ t: Take) {
        do {
            try FileManager.default.trashItem(at: t.url, resultingItemURL: nil)
            takes.removeAll { $0.url == t.url }
        } catch {
            message = "Could not move \(t.url.lastPathComponent) to the Trash: \(error.localizedDescription)"
        }
    }

    public var recordingSeconds: Double {
        recordingStarted.map { Date().timeIntervalSince($0) } ?? 0
    }

    public func insertTakeInJournal(_ t: Take) {
        let body = (try? journal.day(date: today)) ?? ""
        let line = "- Recording \(Self.timeFormatter.string(from: t.at)) · \(format(seconds: t.seconds)) · [\(t.url.lastPathComponent)](\(t.url.absoluteString))\n"
        let base = body.isEmpty ? "# Journal · \(longDate(date: today))\n\n" : (body.hasSuffix("\n") ? body : body + "\n")
        write { try $0.saveDay(date: today, body: base + line) }
    }

    // MARK: Text helpers

    public func format(seconds: Double) -> String { formatClock(seconds: seconds, alwaysHours: false) }
}

extension SessionView {
    func withTitle(_ t: String) -> SessionView {
        var v = self
        v.title = t
        return v
    }
}
