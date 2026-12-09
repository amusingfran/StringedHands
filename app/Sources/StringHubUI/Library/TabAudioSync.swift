import AppKit
import Foundation
import Observation
import StringHubDesign
import StringHubKit
import SwiftUI

/// A tab's recording and the points that tie its bars to the recording's clock, kept in a small
/// Markdown file beside the tab (`Song.gp` → `Song.sync.md`):
///
///     ---
///     audio: Audio/Book/Track 01.mp3
///     ---
///     - bar 1 · 0:03.25
///     - bar 5 · 0:11.80
struct SyncFile: Equatable {
    var audio: String
    /// (bar, seconds into the recording), sorted by bar, times rising.
    var points: [SyncPoint] = []

    static func url(forTab tab: URL) -> URL {
        tab.deletingPathExtension().appendingPathExtension("sync.md")
    }

    static func parse(_ text: String) -> SyncFile? {
        var audio: String?
        var pts: [SyncPoint] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("audio:") {
                audio = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("- bar "), let dot = line.range(of: "·") {
                let bar = UInt32(line.dropFirst(6)[..<dot.lowerBound].trimmingCharacters(in: .whitespaces))
                let t = parseClock(line[dot.upperBound...].trimmingCharacters(in: .whitespaces))
                if let b = bar, let t { pts.append(SyncPoint(bar: b, time: t)) }
            }
        }
        guard let a = audio, !a.isEmpty else { return nil }
        return SyncFile(audio: a, points: normalised(pts))
    }

    var text: String {
        var s = "---\naudio: \(audio)\n---\n"
        for p in points { s += "- bar \(p.bar) · \(Self.clock(p.time))\n" }
        return s
    }

    /// Sorted by bar; a point whose time does not rise is dropped, so the map stays monotonic.
    static func normalised(_ pts: [SyncPoint]) -> [SyncPoint] {
        var out: [SyncPoint] = []
        for p in pts.sorted(by: { $0.bar < $1.bar }) {
            if let last = out.last, p.bar == last.bar || p.time <= last.time { continue }
            out.append(p)
        }
        return out
    }

    static func clock(_ t: Double) -> String {
        String(format: "%d:%05.2f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60))
    }

    static func parseClock(_ s: String) -> Double? {
        let parts = s.split(separator: ":")
        guard parts.count == 2, let m = Double(parts[0]), let sec = Double(parts[1]) else { return Double(s) }
        return m * 60 + sec
    }
}

struct SyncPoint: Equatable {
    var bar: UInt32
    var time: Double
}

/// Piecewise-linear map between score seconds (at 100 %) and recording seconds. With one point the
/// recording runs at the score's tempo from there; with none, they start together.
struct SyncMap {
    /// (score seconds, recording seconds)
    let pairs: [(Double, Double)]

    init(points: [SyncPoint], barStart: (UInt32) -> Double?) {
        pairs = points.compactMap { p in barStart(p.bar).map { ($0, p.time) } }
    }

    init(pairs: [(Double, Double)]) { self.pairs = pairs }

    func audio(_ s: Double) -> Double { Self.map(s, pairs.map { ($0.0, $0.1) }) }
    func score(_ a: Double) -> Double { Self.map(a, pairs.map { ($0.1, $0.0) }) }

    private static func map(_ x: Double, _ p: [(Double, Double)]) -> Double {
        guard let first = p.first else { return x }
        guard p.count > 1 else { return first.1 + (x - first.0) }
        var i = 0
        while i < p.count - 2 && x > p[i + 1].0 { i += 1 }
        let (x0, y0) = p[i], (x1, y1) = p[i + 1]
        guard x1 > x0 else { return y0 + (x - x0) }
        return y0 + (x - x0) * (y1 - y0) / (x1 - x0)
    }
}

/// The open tab's recording: loads and saves its sync file and, while on, plays the recording in
/// place of the synth (`HubStore.setExternal`).
@MainActor
@Observable
final class TabSync: ExternalTransport {
    private(set) var tab: URL?
    private(set) var file: SyncFile?
    /// The recording plays instead of the synth.
    private(set) var active = false
    /// Tap mode: each tap marks where the next bar starts.
    private(set) var tapping = false
    private(set) var nextBar: UInt32 = 1
    let player = AudioTrackPlayer()

    @ObservationIgnored private weak var hub: HubStore?
    @ObservationIgnored private var root: URL = URL(fileURLWithPath: "/")
    @ObservationIgnored private var map = SyncMap(pairs: [])

    func bind(_ hub: HubStore, root: URL) {
        self.hub = hub
        self.root = root
    }

    var audioURL: URL? {
        guard let a = file?.audio else { return nil }
        return a.hasPrefix("/") ? URL(fileURLWithPath: a) : root.appendingPathComponent(a)
    }

    var audioName: String { audioURL?.deletingPathExtension().lastPathComponent ?? "" }

    /// Called when a tab becomes the open one: read its sync file and, if it has one, play along.
    func load(tab u: URL?) {
        // Same tab, still attached (the view came back): leave playback alone.
        if u?.standardizedFileURL == tab?.standardizedFileURL && (hub?.external != nil || !active) { return }
        tapping = false
        tab = u
        file = u.flatMap { try? String(contentsOf: SyncFile.url(forTab: $0), encoding: .utf8) }.flatMap(SyncFile.parse)
        active = false
        if let a = audioURL, FileManager.default.fileExists(atPath: a.path) {
            player.load(a)
            setActive(true)
        }
    }

    func setActive(_ on: Bool) {
        guard let hub, file != nil else { return }
        active = on
        rebuildMap()
        hub.setExternal(on ? self : nil)
    }

    /// Use `audio` (a library path or an absolute one) as this tab's recording.
    func choose(_ audio: URL) {
        guard tab != nil else { return }
        let rootPath = root.standardizedFileURL.path + "/"
        let p = audio.standardizedFileURL.path
        let rel = p.hasPrefix(rootPath) ? String(p.dropFirst(rootPath.count)) : p
        file = SyncFile(audio: rel, points: file?.audio == rel ? file?.points ?? [] : [])
        save()
        player.load(audio)
        setActive(true)
    }

    func remove() {
        guard let t = tab else { return }
        hub?.setExternal(nil)
        player.stop()
        active = false
        tapping = false
        file = nil
        try? FileManager.default.removeItem(at: SyncFile.url(forTab: t))
    }

    func clearPoints() {
        file?.points = []
        save()
        rebuildMap()
    }

    // MARK: Tap along

    /// Start from the top of the recording; every tap marks the start of the next bar.
    func startTapping() {
        guard let hub, file != nil else { return }
        if !active { setActive(true) }
        hub.pause()
        file?.points = []
        rebuildMap()
        nextBar = 1
        tapping = true
        player.setSection(nil)
        player.seek(0)
        hub.seek(map.score(0))
        hub.play()
    }

    func tap() {
        guard tapping, var f = file else { return }
        let t = player.currentTime()
        f.points.append(SyncPoint(bar: nextBar, time: t))
        f.points = SyncFile.normalised(f.points)
        file = f
        nextBar += 1
        rebuildMap()
        if let n = hub?.info?.barCount, nextBar > n { stopTapping() }
    }

    func stopTapping() {
        guard tapping else { return }
        tapping = false
        save()
    }

    private func save() {
        guard let t = tab, let f = file else { return }
        try? f.text.write(to: SyncFile.url(forTab: t), atomically: true, encoding: .utf8)
    }

    private func rebuildMap() {
        let doc = hub?.document
        map = SyncMap(points: file?.points ?? [], barStart: { doc?.barStart(bar: $0) })
    }

    // MARK: ExternalTransport

    var isRunning: Bool { player.isPlaying }

    func play(fromScore seconds: Double) {
        let a = map.audio(seconds)
        player.seek(a >= player.duration - 0.05 ? 0 : max(0, a))
        player.play()
    }

    func pause() {
        player.pause()
        if tapping { stopTapping() }
    }

    func seek(score seconds: Double) { player.seek(max(0, map.audio(seconds))) }
    func scoreTime() -> Double { map.score(player.currentTime()) }
    func setRate(_ rate: Double) { player.setSpeed(rate) }

    func setLoop(_ range: (Double, Double)?, repeating: Bool) {
        player.setRepeat(repeating)
        if repeating, let r = range { player.setSection((max(0, map.audio(r.0)), map.audio(r.1))) } else { player.setSection(nil) }
    }
}

// MARK: - Transport-bar control

/// "Recording" pill: play the tab along with a recording (a book's track, the song) and sync them.
struct RecordingControl: View {
    @Environment(LibraryModel.self) private var lib
    @State private var open = false

    var body: some View {
        let s = lib.tabSync
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "waveform").font(.system(size: 11, weight: .semibold))
                Text(s.active ? "Recording" : "Play along").font(.ui(12, s.active ? .semibold : .medium))
            }
            .foregroundStyle(s.active ? Tokens.hueTools.color : Tokens.inkPrimary.color)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(s.active ? Tokens.washTools.color : .clear, in: .rect(cornerRadius: Radius.xs))
            .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(s.active ? Tokens.hueTools.color : Tokens.borderStrong.color, lineWidth: s.active ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(s.active ? "Playing the recording “\(s.audioName)”; the tab follows it" : "Play the tab along with a recording")
        .popover(isPresented: $open, arrowEdge: .top) {
            RecordingEditor()
                .foregroundStyle(Tokens.inkPrimary.color)
                .presentationBackground(Tokens.surfacePanel.color)
        }
    }
}

struct RecordingEditor: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(HubStore.self) private var store

    var body: some View {
        let s = lib.tabSync
        VStack(alignment: .leading, spacing: 12) {
            Text("Play along with a recording").font(.hub(TypeScale.body, .semibold))
            if s.file == nil {
                Text("Pick the song or the book's track. The recording plays instead of the built-in sound and the tab follows it.")
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .fixedSize(horizontal: false, vertical: true)
                chooser
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "waveform").foregroundStyle(Tokens.hueTools.color)
                    Text(s.audioName).font(.hub(TypeScale.small, .semibold)).lineLimit(1)
                    Spacer()
                    Toggle("Play it", isOn: Binding(get: { s.active }, set: { s.setActive($0) }))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                Text(syncLine(s))
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .fixedSize(horizontal: false, vertical: true)

                if s.tapping {
                    Button { s.tap() } label: {
                        Text("Tap: bar \(s.nextBar) starts now")
                            .font(.hub(TypeScale.body, .semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("t", modifiers: [])
                    HStack {
                        Text("Press T on the first beat of each bar.").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                        Spacer()
                        Button("Done") { s.stopTapping(); store.pause() }
                    }
                } else {
                    HStack {
                        Button { s.startTapping() } label: { Label("Tap to sync", systemImage: "hand.tap") }
                            .buttonStyle(.borderedProminent)
                        if !(s.file?.points.isEmpty ?? true) {
                            Button("Clear sync") { s.clearPoints() }
                        }
                        Spacer()
                        Menu("Change") {
                            chooserItems
                            Divider()
                            Button("Remove recording", role: .destructive) { s.remove() }
                        }
                        .fixedSize()
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 360)
    }

    private func syncLine(_ s: TabSync) -> String {
        let n = s.file?.points.count ?? 0
        switch n {
        case 0: return "Not synced yet: tab and recording start together. Tap along once (press T at each bar) and the tab will follow the recording's tempo, even where it speeds up or slows down."
        case 1: return "Synced from bar \(s.file!.points[0].bar). Tap along through the song for a tighter fit."
        default: return "Synced at \(n) bars. Speed, Repeat and Section work on the recording too."
        }
    }

    private var chooser: some View {
        Menu {
            chooserItems
        } label: {
            Label("Choose a recording", systemImage: "waveform")
        }
        .fixedSize()
    }

    @ViewBuilder private var chooserItems: some View {
        let tracks = lib.list(.audio)
        if !tracks.isEmpty {
            ForEach(tracks.prefix(40), id: \.path) { t in
                Button(t.location.isEmpty ? t.title : "\(t.title) — \(t.location)") { lib.tabSync.choose(lib.url(t.path)) }
            }
            Divider()
        }
        Button("Choose a file…") {
            let p = NSOpenPanel()
            p.allowedContentTypes = [.audio]
            p.message = "Choose the recording to play along with."
            if p.runModal() == .OK, let u = p.url { lib.tabSync.choose(u) }
        }
    }
}
