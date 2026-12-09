import Foundation
import Observation
import QuartzCore

/// Something other than the synth that plays the piece and tells where it is, in score seconds:
/// a recording synced to the tab. While set, the synth stays silent and the cursor follows it.
@MainActor
public protocol ExternalTransport: AnyObject {
    var isRunning: Bool { get }
    func play(fromScore seconds: Double)
    func pause()
    func seek(score seconds: Double)
    /// Where the listener is, in score seconds at 100 %.
    func scoreTime() -> Double
    func setRate(_ rate: Double)
    /// Repeat `range` (score seconds) or, without one, the whole recording; nil `repeating` = off.
    func setLoop(_ range: (Double, Double)?, repeating: Bool)
}

/// Single source of truth for the player UI. Talks to Rust only through `TabDocument` and `Player`.
@MainActor
@Observable
public final class HubStore {
    public enum LoadState: Equatable {
        case empty
        case loading(String)
        case ready
        case error(String)
    }

    public private(set) var state: LoadState = .empty
    public private(set) var document: TabDocument?
    public private(set) var info: SongInfo?
    public private(set) var fileURL: URL?

    /// The track the header and the fretboard describe; always one of `shownTracks`.
    public var selectedTrack: Int = 0 {
        didSet { if !shownTracks.contains(selectedTrack) { shownTracks = [selectedTrack] } }
    }
    /// Tracks drawn in the score, stacked in file order. One track by default.
    public private(set) var shownTracks: [Int] = [0]
    /// Volume per track, 0…1.
    public private(set) var volumes: [Float] = []
    /// The song click's volume, 0…1. Remembered across launches.
    public var clickVolume: Float {
        get { clickVolumeValue }
        set {
            let v = min(1, max(0, newValue))
            guard v != clickVolumeValue else { return }
            clickVolumeValue = v
            UserDefaults.standard.set(v, forKey: "clickVolume")
            player.setClickVolume(volume: v)
        }
    }
    private var clickVolumeValue: Float = min(1, max(0, UserDefaults.standard.object(forKey: "clickVolume") as? Float ?? 1))
    /// "From bar N, show track X" (see `TrackCue`), saved beside the tab.
    public private(set) var cues: [TrackCue] = []
    /// Switch tracks at the cues while the cursor moves. Remembered across launches.
    public var cuesOn: Bool = UserDefaults.standard.object(forKey: "trackCuesOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(cuesOn, forKey: "trackCuesOn"); enteredCue = nil; applyCue() }
    }
    /// The cue the cursor is in; a cue acts once, when the cursor enters it, so choosing another
    /// track by hand holds until the next cue.
    @ObservationIgnored private var enteredCue: TrackCue?

    /// The score scrolls to keep the cursor in view while playing. Scrolling by hand turns it off;
    /// play, a seek or the Follow button turn it back on.
    public var followPlayback = true
    public var view: ViewKind = .tabRhythm
    public var mode: LayoutMode = .page
    /// Score zoom, 50–300 %, in 5 % steps (pinch, ⌘+ / ⌘−, the − / + buttons). Remembered.
    /// Clamped in the setter: a `didSet` that assigns its own property recurses forever under @Observable.
    public var zoom: Double {
        get { zoomValue }
        set {
            let z = (min(3.0, max(0.5, newValue)) * 20).rounded() / 20
            guard z != zoomValue else { return }
            zoomValue = z
            UserDefaults.standard.set(z, forKey: "scoreZoom")
        }
    }
    private var zoomValue: Double = HubStore.savedZoom()
    private static func savedZoom() -> Double {
        let z = UserDefaults.standard.object(forKey: "scoreZoom") as? Double ?? 1
        return min(3.0, max(0.5, z))
    }

    public private(set) var muted: [Bool] = []
    public private(set) var soloed: [Bool] = []
    public private(set) var isPlaying = false
    public private(set) var speed: Double = 1.0
    public var click: Bool = UserDefaults.standard.bool(forKey: "click") {
        didSet { UserDefaults.standard.set(click, forKey: "click"); player.setClick(on: click) }
    }
    public var sound: SoundKind = SoundKind(rawString: UserDefaults.standard.string(forKey: "sound")) {
        didSet { UserDefaults.standard.set(sound.rawString, forKey: "sound"); player.setSound(kind: sound) }
    }
    public private(set) var loopStart: Double?
    public private(set) var loopEnd: Double?
    /// Repeat: the section when one is marked, otherwise the whole piece. Remembered across launches.
    public private(set) var loopOn = UserDefaults.standard.bool(forKey: "repeatPlayback")
    /// 1-based score bar under the cursor; changes at most once per bar (cheap for SwiftUI).
    public private(set) var currentBar: UInt32 = 1
    private var playStartedAt: CFTimeInterval = 0
    public private(set) var recents: [URL] = []
    /// Bumped on every seek so the canvas repositions the cursor even within the same bar.
    public private(set) var seekToken = 0
    public var message: String?
    /// Called whenever the song starts playing (the session starts its clock).
    @ObservationIgnored public var onPlay: (() -> Void)?
    /// A synced recording playing in place of the synth (see `ExternalTransport`).
    public private(set) var external: ExternalTransport?

    /// Play the piece from a synced recording (or, with nil, from the synth again). Speed goes back
    /// to 100 % in the score: with a recording, speed is the recording's rate.
    public func setExternal(_ x: ExternalTransport?) {
        if isPlaying { pause() }
        if x != nil && speed != 1 { setSpeed(1) }
        external = x
        x?.setRate(speed)
        pushLoop()
    }

    @ObservationIgnored public let player: Player
    /// False in previews and tests: no audio stream is ever opened.
    @ObservationIgnored public let audioEnabled: Bool
    @ObservationIgnored private var lastPos: Double = -1
    @ObservationIgnored private var lastPosTime: CFTimeInterval = 0
    @ObservationIgnored private var heardNow: Double = 0
    @ObservationIgnored private var activity: NSObjectProtocol?

    public init(soundDirectory: URL? = nil, audioEnabled: Bool = true) {
        self.audioEnabled = audioEnabled
        let dir = soundDirectory ?? HubStore.defaultSoundDirectory()
        soundFonts = SoundFonts(directory: dir)
        player = Player(soundDir: dir.path)
        player.setSound(kind: sound)
        if audioEnabled { downloadSounds() }
        player.setClick(on: click)
        player.setClickVolume(volume: clickVolume)
        recents = (UserDefaults.standard.stringArray(forKey: "recents") ?? []).map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The SoundFonts behind Realistic and Light (downloaded on first launch, see `SoundFonts`).
    public let soundFonts: SoundFonts

    /// Fetch the SoundFonts if they are missing; the player picks each one up as it arrives.
    public func downloadSounds() {
        soundFonts.download { [weak self] in
            guard let self else { return }
            self.player.setSound(kind: self.sound)
        }
    }

    /// The app keeps its SoundFonts in Application Support; `swift run` uses the repo's assets.
    public static func defaultSoundDirectory() -> URL {
        if Bundle.main.bundlePath.hasSuffix(".app") { return SoundFonts.defaultDirectory() }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../assets/soundfonts").standardized
    }

    // MARK: Files

    /// Runs once the next `open` finishes (routine blocks set their tempo and bars here).
    @ObservationIgnored private var afterOpen: ((HubStore) -> Void)?

    /// Open `url` (or keep it, if it is already open) and then run `then`.
    public func open(_ url: URL, then: @escaping (HubStore) -> Void) {
        if fileURL?.standardizedFileURL == url.standardizedFileURL, state == .ready {
            then(self)
            return
        }
        afterOpen = then
        open(url)
    }

    /// The file being read now (a second `open` of it is ignored; a newer one wins).
    @ObservationIgnored private var loadingURL: URL?

    public func open(_ url: URL) {
        guard loadingURL?.standardizedFileURL != url.standardizedFileURL else { return }
        pause()
        state = .loading(url.lastPathComponent)
        loadingURL = url
        let path = url.path
        Task {
            let result: Result<TabDocument, Error> = await Task.detached { Result { try TabDocument.open(path: path) } }.value
            guard self.loadingURL == url else { return }
            self.loadingURL = nil
            switch result {
            case .success(let doc):
                self.adopt(doc, url: url)
            case .failure(let e):
                self.afterOpen = nil
                self.document = nil
                self.info = nil
                self.state = .error(HubStore.describe(e, url: url))
            }
        }
    }

    /// Synchronous variant for previews and tests.
    public func openNow(_ url: URL) {
        do { adopt(try TabDocument.open(path: url.path), url: url) } catch { state = .error(HubStore.describe(error, url: url)) }
    }

    private func adopt(_ doc: TabDocument, url: URL) {
        document = doc
        let i = doc.info()
        external?.pause()
        external = nil
        info = i
        fileURL = url
        shownTracks = [0]
        selectedTrack = 0
        followPlayback = true
        muted = Array(repeating: false, count: i.tracks.count)
        soloed = muted
        volumes = Array(repeating: 1, count: i.tracks.count)
        player.setVolumes(volumes: volumes)
        let cueText = try? String(contentsOf: TrackCueFile.url(forTab: url), encoding: .utf8)
        cues = TrackCueFile.parse(cueText ?? "").filter { i.tracks.indices.contains($0.track) }
        enteredCue = nil
        applyCue()
        speed = 1.0
        loopStart = nil
        loopEnd = nil
        currentBar = 1
        lastPos = -1
        heardNow = 0
        player.setMutes(muted: muted)
        if audioEnabled { player.load(doc: doc, at: 0) }
        pushLoop()  // after the load, which clears the engine's loop
        state = .ready
        recents.removeAll { $0 == url }
        recents.insert(url, at: 0)
        recents = Array(recents.prefix(5))
        UserDefaults.standard.set(recents.map(\.path), forKey: "recents")
        if let f = afterOpen {
            afterOpen = nil
            f(self)
        }
    }

    /// Human wording for a file that did not open (DESIGN fix 8): what happened and what to do.
    static func describe(_ e: Error, url: URL? = nil) -> String {
        let detail: String = {
            if case .File(let m) = e as? HubError { return m }
            return "\(e)"
        }()
        if url?.pathExtension.lowercased() == "ly" {
            // "format: line 4, column 12: 3 is not a duration (…)" → "Line 4, column 12: 3 is not a duration (…)."
            var d = detail.replacingOccurrences(of: "format: ", with: "")
            d = d.prefix(1).uppercased() + d.dropFirst()
            return "This LilyPond exercise could not be read. \(d)\(d.hasSuffix(".") || d.hasSuffix(")") ? "" : ".")"
        }
        if detail.contains("GP3") {
            return "This Guitar Pro file uses the legacy GP3 to GP5 format, arriving in Phase 5. Export it as .gpx or .gp to open it today."
        }
        return "This file could not be read. It may be damaged; try exporting it again as .gpx or .gp."
    }

    // MARK: Transport

    public func togglePlay() { isPlaying ? pause() : play() }

    public func play() {
        guard document != nil, audioEnabled else { return }
        if let x = external {
            x.play(fromScore: heardNow)
            playStartedAt = CACurrentMediaTime()
            isPlaying = true
            onPlay?()
            return
        }
        player.play()
        isPlaying = true
        followPlayback = true
        playStartedAt = CACurrentMediaTime()
        lastPos = -1
        onPlay?()
        activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Playing a tab")
    }

    public func pause() {
        guard isPlaying else { return }
        if let x = external {
            x.pause()
            heardNow = x.scoreTime()
            isPlaying = false
            return
        }
        player.pause()
        isPlaying = false
        if let a = activity { ProcessInfo.processInfo.endActivity(a) }
        activity = nil
    }

    public func goToStart() {
        seek(loopOn ? (loopStart ?? 0) : 0)
    }

    public func seek(_ seconds: Double) {
        if let x = external { x.seek(score: seconds) } else if audioEnabled { player.seek(seconds: seconds) }
        heardNow = seconds
        lastPos = -1
        followPlayback = true
        seekToken &+= 1
        updateBar()
    }

    /// Where the listener is now: the engine's position extrapolated with the host clock between audio
    /// callbacks, minus the output latency the driver reports. Call once per display frame.
    public func heardPosition() -> Double {
        if let x = external {
            heardNow = max(0, x.scoreTime())
            if isPlaying && !x.isRunning { isPlaying = false }
            updateBar()
            return heardNow
        }
        let st = player.state()
        let now = CACurrentMediaTime()
        if st.position != lastPos {
            lastPos = st.position
            lastPosTime = now
        }
        var p = lastPos
        if isPlaying && st.playing {
            p += min(now - lastPosTime, 0.1)
        }
        heardNow = max(0, p - st.latency)
        // The engine clears `finished` only when it handles Play: ignore a stale flag right after Play.
        if st.finished && isPlaying && now - playStartedAt > 0.4 {
            pause()
            seek(0)
        }
        updateBar()
        return heardNow
    }

    /// Last value from `heardPosition()` (no FFI call).
    public var lastHeard: Double { heardNow }

    private func updateBar() {
        if let c = document?.cursorAt(seconds: heardNow), c.bar != currentBar {
            currentBar = c.bar
            applyCue()
        }
    }

    // MARK: Track cues

    /// Show the cue's track for the bar under the cursor. With one track shown it replaces it; with
    /// several shown it becomes the selected one (and is added if hidden).
    private func applyCue() {
        guard cuesOn, let c = TrackCueFile.active(cues, at: currentBar), c != enteredCue else { return }
        enteredCue = c
        guard c.track != selectedTrack, info?.tracks.indices.contains(c.track) == true else { return }
        if shownTracks.count == 1 {
            shownTracks = [c.track]
        } else if !shownTracks.contains(c.track) {
            shownTracks = (shownTracks + [c.track]).sorted()
        }
        selectedTrack = c.track
    }

    /// Cue the selected track from `bar` on (replacing a cue already at that bar).
    public func addCue(bar: UInt32, track: Int) {
        cues.removeAll { $0.bar == bar }
        cues.append(TrackCue(bar: bar, track: track))
        cues.sort { $0.bar < $1.bar }
        saveCues()
    }

    public func updateCue(_ old: TrackCue, to new: TrackCue) {
        cues.removeAll { $0 == old || $0.bar == new.bar }
        cues.append(new)
        cues.sort { $0.bar < $1.bar }
        saveCues()
        enteredCue = nil
        applyCue()
    }

    public func removeCue(_ c: TrackCue) {
        cues.removeAll { $0 == c }
        saveCues()
    }

    private func saveCues() {
        guard let url = fileURL else { return }
        let file = TrackCueFile.url(forTab: url)
        if cues.isEmpty {
            try? FileManager.default.removeItem(at: file)
            return
        }
        let names = info?.tracks.map(\.name) ?? []
        do {
            try TrackCueFile.text(cues, names: names).write(to: file, atomically: true, encoding: .utf8)
        } catch {
            message = "The cues could not be saved: \(error.localizedDescription)"
        }
    }

    // MARK: Tracks

    public func toggleMute(_ i: Int) {
        guard muted.indices.contains(i) else { return }
        muted[i].toggle()
        pushMutes()
    }

    public func toggleSolo(_ i: Int) {
        guard soloed.indices.contains(i) else { return }
        soloed[i].toggle()
        pushMutes()
    }

    /// Show or hide `i` in the score. The last shown track stays.
    public func toggleShown(_ i: Int) {
        guard info?.tracks.indices.contains(i) == true else { return }
        if let at = shownTracks.firstIndex(of: i) {
            guard shownTracks.count > 1 else { return }
            shownTracks.remove(at: at)
            if selectedTrack == i { selectedTrack = shownTracks[0] }
        } else {
            shownTracks = (shownTracks + [i]).sorted()
        }
    }

    /// Show every track, or only the selected one again.
    public func showAllTracks(_ all: Bool) {
        guard let n = info?.tracks.count, n > 0 else { return }
        shownTracks = all ? Array(0..<n) : [selectedTrack]
    }

    public func setVolume(_ v: Float, track i: Int) {
        guard volumes.indices.contains(i) else { return }
        volumes[i] = min(1, max(0, v))
        player.setVolumes(volumes: volumes)
    }

    /// Effective mute: muted, or another track is soloed.
    public func isSilenced(_ i: Int) -> Bool {
        muted[i] || (soloed.contains(true) && !soloed[i])
    }

    private func pushMutes() {
        player.setMutes(muted: muted.indices.map(isSilenced))
    }

    // MARK: Speed and loop

    public static let speeds = stride(from: 0.5, through: 1.25001, by: 0.05).map { $0 }

    public func setSpeed(_ s: Double) {
        guard let doc = document else { return }
        let s = min(1.25, max(0.5, (s * 20).rounded() / 20))
        guard s != speed else { return }
        if let x = external {
            speed = s
            x.setRate(s)
            return
        }
        let ratio = speed / s
        let at = heardNow * ratio
        doc.setSpeed(speed: s)
        speed = s
        loopStart = loopStart.map { $0 * ratio }
        loopEnd = loopEnd.map { $0 * ratio }
        if audioEnabled { player.load(doc: doc, at: at) }
        heardNow = at
        lastPos = -1
        pushLoop()
    }

    public func markLoopStart() {
        guard let b = document?.barBoundsAt(seconds: heardNow), b.count == 2 else { return }
        loopStart = b[0]
        if let e = loopEnd, e <= b[0] { loopEnd = b[1] }
        if loopEnd == nil { loopEnd = b[1] }
        pushLoop()
    }

    public func markLoopEnd() {
        guard let b = document?.barBoundsAt(seconds: heardNow), b.count == 2 else { return }
        loopEnd = b[1]
        if let s = loopStart, s >= b[1] { loopStart = b[0] }
        if loopStart == nil { loopStart = b[0] }
        loopOn = true
        pushLoop()
    }

    /// Repeat on or off. Without a section it repeats the whole piece.
    public func toggleLoop() {
        loopOn.toggle()
        UserDefaults.standard.set(loopOn, forKey: "repeatPlayback")
        pushLoop()
    }

    /// The section as 1-based bars (first, last), when one is marked.
    public var sectionBars: (UInt32, UInt32)? {
        guard let a = loopStart, let b = loopEnd, let d = document,
              let c1 = d.cursorAt(seconds: a + 0.0005), let c2 = d.cursorAt(seconds: max(a, b - 0.0005)) else { return nil }
        return (c1.bar, c2.bar)
    }

    /// Loop score bars `from`…`to` (1-based, inclusive) and jump to the start. False if a bar is never played.
    @discardableResult
    public func setLoop(bars from: UInt32, to: UInt32) -> Bool {
        guard let doc = document, let a = doc.barStart(bar: from), let last = doc.barStart(bar: max(from, to)) else { return false }
        let b = doc.barBoundsAt(seconds: last)
        guard b.count == 2 else { return false }
        loopStart = a
        loopEnd = b[1]
        loopOn = true
        pushLoop()
        seek(a)
        return true
    }

    /// Remove the section; Repeat stays as it was and then covers the whole piece.
    public func clearLoop() {
        loopStart = nil
        loopEnd = nil
        pushLoop()
    }

    /// Play at `bpm` (as a speed relative to the score's first tempo, within 50–125 %).
    public func setTargetBPM(_ bpm: Double) {
        guard let t = info?.tempoBpm, t > 0, bpm > 0 else { return }
        setSpeed(bpm / t)
    }

    private func pushLoop() {
        guard audioEnabled else { return }
        if let x = external {
            if let a = loopStart, let b = loopEnd { x.setLoop((a, b), repeating: loopOn) } else { x.setLoop(nil, repeating: loopOn) }
            return
        }
        if loopOn, let a = loopStart, let b = loopEnd {
            player.setLoop(start: a, end: b)
        } else if loopOn, let whole = wholePiece() {
            player.setLoop(start: whole.0, end: whole.1)
        } else {
            player.setLoop(start: nil, end: nil)
        }
    }

    /// Start of bar 1 and end of the last bar, in seconds at the current speed.
    private func wholePiece() -> (Double, Double)? {
        guard let doc = document, let n = info?.barCount, n > 0,
              let a = doc.barStart(bar: 1), let last = doc.barStart(bar: n) else { return nil }
        let b = doc.barBoundsAt(seconds: last)
        return b.count == 2 && b[1] > a ? (a, b[1]) : nil
    }

    /// Previews only: show the playing state without sound.
    public func setPreviewPlaying(_ on: Bool) { if !audioEnabled { isPlaying = on } }

    /// Jump `delta` bars from the bar under the cursor (as played, repeats unfolded).
    public func stepBar(_ delta: Int) {
        guard let doc = document, let n = info?.barCount, n > 0 else { return }
        let target = UInt32(min(Int(n), max(1, Int(currentBar) + delta)))
        // Within the current bar, "previous" first goes back to its start.
        if delta < 0, let start = doc.barStart(bar: currentBar), heardNow - start > 0.25 {
            seek(start)
        } else if let t = doc.barStart(bar: target) {
            seek(t)
        }
    }

    /// Length of the piece at the current speed, seconds.
    public var duration: Double { document?.duration() ?? 0 }

    /// "m:ss".
    public static func clock(_ s: Double) -> String {
        let t = Int(max(0, s).rounded(.down))
        return "\(t / 60):" + String(format: "%02d", t % 60)
    }

    public var barLabel: String {
        "Bar \(currentBar) of \(info?.barCount ?? 0)"
    }
}

public extension SoundKind {
    init(rawString: String?) {
        switch rawString {
        case "light": self = .light
        case "synthetic": self = .synthetic
        default: self = .realistic
        }
    }
    var rawString: String {
        switch self { case .realistic: "realistic"; case .light: "light"; case .synthetic: "synthetic" }
    }
    var label: String {
        switch self { case .realistic: "Realistic"; case .light: "Light"; case .synthetic: "Synthetic" }
    }
}
