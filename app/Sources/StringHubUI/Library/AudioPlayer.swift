import AVFoundation
import Observation
import StringHubDesign
import StringHubKit
import SwiftUI

/// Plays one practice track (book audio, backing track, a song) at 50–125 % speed without
/// changing its pitch, with Repeat and a Section, like the tab player. The engine runs only while
/// playing and the position timer only while playing, so a paused track costs no CPU.
@MainActor
@Observable
public final class AudioTrackPlayer {
    public private(set) var url: URL?
    public private(set) var duration: Double = 0
    public private(set) var isPlaying = false
    /// Seconds into the file, updated while playing.
    public private(set) var position: Double = 0
    public private(set) var speed: Double = 1
    public private(set) var repeatOn = UserDefaults.standard.bool(forKey: "audioRepeat")
    public private(set) var sectionStart: Double?
    public private(set) var sectionEnd: Double?
    /// Peak per bin (0…1) for the waveform; filled in the background after loading.
    public private(set) var peaks: [Float] = []
    public private(set) var error: String?
    /// Called when this player starts, so other players can stop.
    @ObservationIgnored public var onPlay: (() -> Void)?

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()
    private var file: AVAudioFile?
    private var startPosition: Double = 0
    private var scheduleID = 0
    private var timer: Timer?
    private var wired = false

    public init() {}

    public func load(_ u: URL) {
        guard u != url else { return }
        stop()
        url = u
        error = nil
        peaks = []
        sectionStart = nil
        sectionEnd = nil
        position = 0
        do {
            let f = try AVAudioFile(forReading: u)
            file = f
            duration = Double(f.length) / f.processingFormat.sampleRate
            wire(format: f.processingFormat)
            let path = u
            Task.detached(priority: .utility) {
                let p = Self.computePeaks(path, bins: 900)
                await MainActor.run { [weak self] in if self?.url == path { self?.peaks = p } }
            }
        } catch {
            file = nil
            duration = 0
            self.error = "This audio file could not be read (\(error.localizedDescription))."
        }
    }

    private func wire(format: AVAudioFormat) {
        if !wired {
            engine.attach(node)
            engine.attach(pitch)
            wired = true
        }
        engine.disconnectNodeOutput(node)
        engine.disconnectNodeOutput(pitch)
        engine.connect(node, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
        pitch.rate = Float(speed)
    }

    // MARK: Transport

    public func togglePlay() { isPlaying ? pause() : play() }

    public func play() {
        guard file != nil else { return }
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            self.error = "Audio output could not start (\(error.localizedDescription))."
            return
        }
        if position >= duration - 0.05 { position = loopRange.0 }
        schedule(from: position)
        node.play()
        isPlaying = true
        startTimer()
        onPlay?()
    }

    public func pause() {
        guard isPlaying else { return }
        position = currentTime()
        scheduleID += 1
        node.stop()
        engine.pause()
        isPlaying = false
        timer?.invalidate()
        timer = nil
    }

    public func stop() {
        pause()
        if engine.isRunning { engine.stop() }
    }

    public func seek(_ seconds: Double) {
        let t = min(max(0, seconds), max(0, duration - 0.01))
        position = t
        if isPlaying {
            schedule(from: t)
            node.play()
        }
    }

    public func skip(_ delta: Double) { seek(currentTime() + delta) }

    public func setSpeed(_ s: Double) {
        speed = min(1.25, max(0.5, (s * 20).rounded() / 20))
        pitch.rate = Float(speed)
    }

    public func toggleRepeat() {
        repeatOn.toggle()
        UserDefaults.standard.set(repeatOn, forKey: "audioRepeat")
        if isPlaying { schedule(from: currentTime()); node.play() }
    }

    public func markSectionStart() {
        let t = currentTime()
        sectionStart = t
        if let e = sectionEnd, e <= t + 0.2 { sectionEnd = min(duration, t + 4) }
        if sectionEnd == nil { sectionEnd = min(duration, t + 4) }
        if isPlaying { schedule(from: currentTime()); node.play() }
    }

    public func markSectionEnd() {
        let t = currentTime()
        sectionEnd = t
        if sectionStart == nil || sectionStart! >= t - 0.2 { sectionStart = max(0, t - 4) }
        if isPlaying { schedule(from: currentTime()); node.play() }
    }

    /// Set the section directly (seconds into the file); nil clears it.
    public func setSection(_ r: (Double, Double)?) {
        sectionStart = r?.0
        sectionEnd = r?.1
        if isPlaying { schedule(from: currentTime()); node.play() }
    }

    /// Repeat without remembering it (the tab player owns its own Repeat setting).
    public func setRepeat(_ on: Bool) {
        guard on != repeatOn else { return }
        repeatOn = on
        if isPlaying { schedule(from: currentTime()); node.play() }
    }

    public func clearSection() {
        sectionStart = nil
        sectionEnd = nil
        if isPlaying { schedule(from: currentTime()); node.play() }
    }

    /// What plays: the section when one is set, otherwise the whole file.
    private var loopRange: (Double, Double) {
        if let a = sectionStart, let b = sectionEnd, b > a { return (a, b) }
        return (0, duration)
    }

    /// Queue audio from `t` to the end of the range; at the end, start again (Repeat) or stop.
    private func schedule(from t: Double) {
        guard let f = file else { return }
        scheduleID += 1
        let id = scheduleID
        node.stop()
        let (a, b) = loopRange
        let from = (t < a || t >= b) ? a : t
        let sr = f.processingFormat.sampleRate
        let start = AVAudioFramePosition(from * sr)
        let frames = AVAudioFrameCount(max(1, (b - from) * sr))
        startPosition = from
        position = from
        node.scheduleSegment(f, startingFrame: start, frameCount: frames, at: nil,
                             completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.segmentEnded(id) }
        }
    }

    private func segmentEnded(_ id: Int) {
        guard id == scheduleID, isPlaying else { return }
        if repeatOn {
            schedule(from: loopRange.0)
            node.play()
        } else {
            pause()
            position = loopRange.0
        }
    }

    /// Seconds into the file from the node's clock (file time, whatever the speed).
    public func currentTime() -> Double {
        guard isPlaying, let nt = node.lastRenderTime, let pt = node.playerTime(forNodeTime: nt), let f = file else { return position }
        return min(duration, startPosition + Double(pt.sampleTime) / f.processingFormat.sampleRate)
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let s = self { s.position = s.currentTime() } }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    nonisolated static func computePeaks(_ url: URL, bins: Int) -> [Float] {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0 else { return [] }
        let chunk = AVAudioFrameCount(max(1, Int(f.length) / bins))
        guard let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: chunk) else { return [] }
        var out: [Float] = []
        out.reserveCapacity(bins)
        while f.framePosition < f.length && out.count < bins {
            guard (try? f.read(into: buf, frameCount: chunk)) != nil, let ch = buf.floatChannelData else { break }
            var m: Float = 0
            let n = Int(buf.frameLength)
            var i = 0
            // Every 8th sample is plenty for a drawing.
            while i < n { m = max(m, abs(ch[0][i])); i += 8 }
            out.append(m)
        }
        let top = max(out.max() ?? 1, 0.001)
        return out.map { $0 / top }
    }
}

// MARK: - Page

struct AudioPage: View {
    @Environment(LibraryModel.self) private var lib
    let path: String

    var body: some View {
        let p = lib.audio
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    HubBadgeIcon("waveform", hue: Tokens.hueTools, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
                            .font(.hub(24, .semibold))
                            .lineLimit(2)
                        Text(folderLine)
                            .font(.hub(TypeScale.small))
                            .foregroundStyle(Tokens.inkMuted.color)
                    }
                    Spacer()
                    IconButton(symbol: "folder", label: "Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([lib.url(path)])
                    }
                }

                if let e = p.error {
                    Text(e).font(.hub(TypeScale.body)).foregroundStyle(Tokens.statusWarn.color)
                }

                VStack(alignment: .leading, spacing: 12) {
                    TrackWaveform(player: p)
                        .frame(height: 120)
                    HStack {
                        Text(Self.clock(p.position)).monospacedDigit()
                        Spacer()
                        Text(Self.clock(p.duration)).monospacedDigit()
                    }
                    .font(.hub(TypeScale.small, .medium))
                    .foregroundStyle(Tokens.inkMuted.color)
                    controls(p)
                }
                .padding(18)
                .hubCard(tint: Tokens.hueTools)

                Text("Click the waveform to jump. Speed changes keep the pitch. Section repeats the part between its start and end; with Repeat on, the whole track loops when no section is set.")
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(Tokens.surfaceCanvas.color)
        .task(id: path) { p.load(lib.url(path)) }
    }

    private var folderLine: String {
        let parts = path.split(separator: "/").dropLast()
        return parts.isEmpty ? "Audio" : parts.joined(separator: " › ")
    }

    private func controls(_ p: AudioTrackPlayer) -> some View {
        HStack(spacing: 8) {
            Button { p.togglePlay() } label: {
                HubIcon(p.isPlaying ? "pause.fill" : "play.fill", size: 15, filled: true)
                    .foregroundStyle(Tokens.ctaInk.color)
                    .frame(width: 40, height: 30)
                    .background(Tokens.ctaFill.color, in: .rect(cornerRadius: Radius.xs))
            }
            .buttonStyle(MonolithPress())
            .help(p.isPlaying ? "Pause  Space" : "Play  Space")
            IconButton(symbol: "gobackward.5", label: "Back 5 seconds") { p.skip(-5) }
            IconButton(symbol: "goforward.5", label: "Forward 5 seconds") { p.skip(5) }

            Hairline(vertical: true).frame(height: 20)
            IconButton(symbol: "minus", label: "Slower") { p.setSpeed(p.speed - 0.05) }
            Text("\(Int((p.speed * 100).rounded())) %")
                .font(.hub(TypeScale.small, .semibold))
                .foregroundStyle(p.speed == 1 ? Tokens.inkPrimary.color : Tokens.hueTools.color)
                .frame(width: 48)
            IconButton(symbol: "plus", label: "Faster") { p.setSpeed(p.speed + 0.05) }

            Hairline(vertical: true).frame(height: 20)
            toggle("repeat", "Repeat", on: p.repeatOn, help: "Play over and over") { p.toggleRepeat() }
            toggle("arrow.right.to.line", "Start", on: p.sectionStart != nil, help: "Section starts here") { p.markSectionStart() }
            toggle("arrow.left.to.line", "End", on: p.sectionEnd != nil, help: "Section ends here") { p.markSectionEnd() }
            if p.sectionStart != nil {
                Button("Clear section") { p.clearSection() }
                    .buttonStyle(.plain)
                    .font(.ui(12, .medium))
                    .foregroundStyle(Tokens.inkMuted.color)
            }
            Spacer()
        }
    }

    private func toggle(_ icon: String, _ text: String, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(text).font(.ui(12, on ? .semibold : .medium))
            }
            .foregroundStyle(on ? Tokens.statusWarn.color : Tokens.inkPrimary.color)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(on ? Tokens.statusWarn.color.opacity(0.16) : .clear, in: .rect(cornerRadius: Radius.xs))
            .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(on ? Tokens.statusWarn.color : Tokens.borderStrong.color, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    static func clock(_ s: Double) -> String {
        let t = max(0, s)
        return String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60))
    }
}

/// Peaks drawn once; the section shading and the playhead sit on top.
struct TrackWaveform: View {
    let player: AudioTrackPlayer

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    let peaks = player.peaks
                    guard !peaks.isEmpty else { return }
                    let step = size.width / CGFloat(peaks.count)
                    var path = Path()
                    for (i, p) in peaks.enumerated() {
                        let x = CGFloat(i) * step
                        let ph = max(1, CGFloat(p) * size.height * 0.92)
                        path.addRoundedRect(in: CGRect(x: x, y: (size.height - ph) / 2, width: max(1, step * 0.7), height: ph),
                                            cornerSize: CGSize(width: 0.5, height: 0.5))
                    }
                    ctx.fill(path, with: .color(Tokens.hueTools.color.opacity(0.75)))
                }
                if let a = player.sectionStart, let b = player.sectionEnd, player.duration > 0 {
                    Rectangle()
                        .fill(Tokens.statusWarn.color.opacity(0.16))
                        .overlay(Rectangle().strokeBorder(Tokens.statusWarn.color.opacity(0.6), lineWidth: 1))
                        .frame(width: max(2, CGFloat((b - a) / player.duration) * w), height: h)
                        .offset(x: CGFloat(a / player.duration) * w)
                }
                if player.duration > 0 {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Tokens.inkPrimary.color)
                        .frame(width: 3, height: h)
                        .offset(x: CGFloat(player.position / player.duration) * w - 1.5)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { p in
                guard player.duration > 0 else { return }
                player.seek(Double(p.x / w) * player.duration)
            }
        }
    }
}
