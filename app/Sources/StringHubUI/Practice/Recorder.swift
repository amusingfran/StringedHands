import AppKit
import AudioCore
import AVFoundation
import Observation
import StringHubDesign
import SwiftUI

/// Takes are for listening back: one tap records what you play now, tagged with the piece and the tempo;
/// the list under it is that piece's history, newest first, each with its waveform and a play button,
/// so this week's take sits next to last week's. The microphone opens only while recording (or while
/// "Check level" is on), so other apps' audio is never held in a headset's call profile afterwards.
struct RecorderPanel: View {
    @Environment(SessionStore.self) private var s
    @State private var player = TakePlayer.shared
    @State private var scope: Scope = .piece
    @State private var checking = false

    enum Scope: String { case piece, all }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(16)
            Hairline()
            takesList
        }
        .frame(width: 380)
        .onAppear { if s.currentResource == nil { scope = .all } }
        .onDisappear {
            if checking { s.releaseInput("recorder"); checking = false }
        }
    }

    // MARK: Record

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button { player.stop(); s.toggleRecording() } label: {
                    HStack(spacing: 8) {
                        if s.tuner.isRecording {
                            RoundedRectangle(cornerRadius: 2).fill(Tokens.ctaInk.color).frame(width: 11, height: 11)
                            Text("Stop recording")
                        } else {
                            Circle().fill(Tokens.statusDanger.color).frame(width: 11, height: 11)
                            Text("Record take")
                        }
                        Text("⌘R").font(.ui(12, .semibold)).opacity(0.75)
                    }
                    .font(.hub(TypeScale.body, .semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .foregroundStyle(s.tuner.isRecording ? Tokens.accentOnFill.color : Tokens.statusDanger.color)
                    .background(s.tuner.isRecording ? Tokens.statusDanger.color : Tokens.statusDanger.wash().color, in: .rect(cornerRadius: Radius.sm))
                    .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Tokens.statusDanger.color.opacity(0.35), lineWidth: 1))
                    .contentShape(.rect(cornerRadius: Radius.sm))
                }
                .buttonStyle(MonolithPress())
                .keyboardShortcut("r", modifiers: .command)
                .accessibilityLabel(s.tuner.isRecording ? "Stop recording" : "Record")
                if s.tuner.isRecording {
                    Text("Recording…")
                        .font(.hub(TypeScale.small, .semibold))
                        .foregroundStyle(Tokens.statusDanger.color)
                }
                Spacer()
            }
            if s.tuner.isRecording || checking {
                LevelMeter(tuner: s.tuner).frame(height: 14).accessibilityHidden(true)
                    .help("Input level. Aim for peaks near −6 dB; lower the interface gain if it clips.")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(tagLine)
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    HubIcon("mic", size: 13)
                    Text(s.tuner.devices.activeInput?.name ?? "No input")
                        .lineLimit(1)
                    Spacer()
                    if !s.tuner.isRecording {
                        Button(checking ? "Stop checking" : "Check level") {
                            checking.toggle()
                            if checking { s.acquireInput("recorder") } else { s.releaseInput("recorder") }
                        }
                        .buttonStyle(.link)
                    }
                }
                .font(.hub(TypeScale.small))
                .foregroundStyle(Tokens.inkMuted.color)
                if s.tuner.devices.activeInput?.isBluetooth == true {
                    Label("A Bluetooth headset’s mic switches it to call quality while recording; music sounds muffled until you stop. Choose the interface in Settings › Audio.",
                          systemImage: "exclamationmark.triangle")
                        .font(.hub(TypeScale.small))
                        .foregroundStyle(Tokens.statusWarn.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var tagLine: String {
        var parts = ["Tagged with"]
        parts.append(s.currentResource ?? "no piece open")
        if s.metronome.isPlaying { parts.append("\(s.metronome.bpm) bpm") }
        return parts.joined(separator: " ")
    }

    // MARK: Takes

    private var visible: [SessionStore.Take] {
        guard scope == .piece, let r = s.currentResource else { return s.takes }
        return s.takes.filter { $0.resource?.lowercased() == r.lowercased() }
    }

    @ViewBuilder private var takesList: some View {
        HStack {
            Picker("Takes", selection: $scope) {
                Text("This piece").tag(Scope.piece)
                Text("All takes").tag(Scope.all)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(s.currentResource == nil)
            Spacer()
            IconButton(symbol: "folder", label: "Open the Recordings folder") {
                try? FileManager.default.createDirectory(at: s.recordingsFolder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(s.recordingsFolder)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        let list = visible
        if list.isEmpty {
            Text(scope == .piece && s.currentResource != nil
                 ? "No takes of this piece yet. Record one, then again next week to hear the difference."
                 : "No takes yet. Takes are WAV files in \(s.dataFolder.lastPathComponent)/Recordings.")
                .font(.hub(TypeScale.small))
                .foregroundStyle(Tokens.inkMuted.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(list) { t in
                        TakeRow(take: t, showResource: scope == .all, player: player)
                        Hairline()
                    }
                }
            }
            .frame(maxHeight: 320)
        }
    }
}

struct TakeRow: View {
    @Environment(SessionStore.self) private var s
    let take: SessionStore.Take
    let showResource: Bool
    let player: TakePlayer

    var body: some View {
        let playing = player.url == take.url && player.isPlaying
        HStack(spacing: 10) {
            Button { player.toggle(take.url) } label: {
                HubIcon(playing ? "pause.fill" : "play.fill", size: 14, filled: true)
                    .foregroundStyle(playing ? Tokens.ctaInk.color : Tokens.hueVideos.color)
                    .frame(width: 28, height: 28)
                    .background(playing ? Tokens.ctaFill.color : Tokens.washVideos.color, in: .rect(cornerRadius: Radius.xs))
                    .contentShape(.rect(cornerRadius: Radius.xs))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playing ? "Pause take" : "Play take")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(when).font(.hub(TypeScale.small, .medium))
                    if let b = take.bpm { Text("\(b) bpm").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color) }
                    Spacer(minLength: 4)
                    Text(s.format(seconds: take.seconds)).font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                }
                if showResource, let r = take.resource {
                    Text(r).font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color).lineLimit(1)
                }
                Waveform(url: take.url, progress: player.url == take.url ? player.progress : 0) { f in
                    player.play(take.url, at: f)
                }
                .frame(height: 22)
            }
            Menu {
                Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([take.url]) }
                Button("Add to Journal", systemImage: "text.badge.plus") { s.insertTakeInJournal(take) }
                Divider()
                Button("Move to Trash", systemImage: "trash") {
                    if player.url == take.url { player.stop() }
                    s.trash(take)
                }
            } label: {
                HubIcon("ellipsis", size: 16).frame(width: 24, height: 28)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Take actions")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var when: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        if Calendar.current.isDateInToday(take.at) { f.dateFormat = "'Today' HH:mm" }
        else if Calendar.current.isDateInYesterday(take.at) { f.dateFormat = "'Yesterday' HH:mm" }
        else { f.dateFormat = "MMM d · HH:mm" }
        return f.string(from: take.at)
    }
}

/// Peak envelope of a take, drawn as bars; the played part in accent. Click to seek.
struct Waveform: View {
    let url: URL
    var progress: Double
    var seek: (Double) -> Void
    @State private var peaks: [Float] = []

    var body: some View {
        GeometryReader { g in
            Canvas { ctx, size in
                guard !peaks.isEmpty else { return }
                let w = size.width / CGFloat(peaks.count)
                for (i, p) in peaks.enumerated() {
                    let h = max(1.5, CGFloat(p) * size.height)
                    let r = CGRect(x: CGFloat(i) * w, y: (size.height - h) / 2, width: max(1, w - 1), height: h)
                    let played = Double(i) / Double(peaks.count) < progress
                    ctx.fill(Path(r), with: .color(played ? Tokens.accentSignal.color : Tokens.notationLine.color))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { p in seek(min(max(p.x / g.size.width, 0), 1)) }
        }
        .task(id: url) { peaks = await WaveformCache.shared.peaks(url) }
        .accessibilityHidden(true)
    }
}

/// Peaks are computed once per file, off the main thread, from a strided read of the samples.
actor WaveformCache {
    static let shared = WaveformCache()
    private var cache: [URL: [Float]] = [:]

    func peaks(_ url: URL, bins: Int = 90) -> [Float] {
        if let p = cache[url] { return p }
        guard let f = try? AVAudioFile(forReading: url), f.length > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)),
              (try? f.read(into: buf)) != nil, let ch = buf.floatChannelData?[0] else { return [] }
        let n = Int(buf.frameLength)
        let per = max(1, n / bins)
        var out = [Float](repeating: 0, count: bins)
        for b in 0..<bins {
            var m: Float = 0
            var i = b * per
            let end = min(n, i + per)
            while i < end { m = max(m, abs(ch[i])); i += 4 }
            out[b] = m
        }
        let top = max(out.max() ?? 1, 0.05)
        out = out.map { $0 / top }
        cache[url] = out
        return out
    }
}

/// One take plays at a time (AVAudioPlayer, system output). Progress updates while playing only.
@MainActor
@Observable
final class TakePlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = TakePlayer()
    private(set) var url: URL?
    private(set) var isPlaying = false
    private(set) var progress: Double = 0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var timer: Timer?

    func toggle(_ u: URL) {
        if url == u, let p = player {
            if p.isPlaying { p.pause(); isPlaying = false; stopTimer() } else { p.play(); isPlaying = true; startTimer() }
        } else {
            play(u, at: 0)
        }
    }

    func play(_ u: URL, at fraction: Double) {
        if url != u {
            stop()
            guard let p = try? AVAudioPlayer(contentsOf: u) else { return }
            p.delegate = self
            player = p
            url = u
        }
        guard let p = player else { return }
        p.currentTime = fraction * p.duration
        p.play()
        isPlaying = true
        progress = fraction
        startTimer()
    }

    func stop() {
        player?.stop()
        player = nil
        url = nil
        isPlaying = false
        progress = 0
        stopTimer()
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.player, p.duration > 0 else { return }
                self.progress = p.currentTime / p.duration
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() { timer?.invalidate(); timer = nil }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        MainActor.assumeIsolated {
            isPlaying = false
            progress = 0
            stopTimer()
        }
    }
}
