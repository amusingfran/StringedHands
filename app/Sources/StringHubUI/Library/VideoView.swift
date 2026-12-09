import AppKit
import Observation
import StringHubDesign
import StringHubKit
import SwiftUI
import WebKit

/// Talks to the official YouTube IFrame Player API inside a WKWebView. The page is local HTML loaded
/// with a fixed `baseURL`, so the embed request carries a Referer (without one YouTube answers with
/// error 153). Nothing is ever downloaded; the app only plays the embed.
@MainActor
@Observable
final class YouTubeController: NSObject, WKScriptMessageHandler {
    enum Phase: Equatable { case loading, ready, failed(String) }

    var phase: Phase = .loading
    var playing = false
    /// Active segment loop (start, end) and the speed it plays at.
    var loop: (start: Double, end: Double)?
    var speed = 1.0
    var duration = 0.0

    @ObservationIgnored weak var web: WKWebView?
    @ObservationIgnored private(set) var videoID = ""

    static let base = URL(string: "https://stringhub.invalid/")!

    func html(for id: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}#p{position:absolute;inset:0;width:100%;height:100%}</style>
        </head><body><div id="p"></div>
        <script>
        var player=null, loop=null, timer=null;
        function post(m){ window.webkit.messageHandlers.hub.postMessage(m); }
        function onYouTubeIframeAPIReady(){
          player=new YT.Player('p',{videoId:'\(id)',width:'100%',height:'100%',
            playerVars:{playsinline:1,rel:0,origin:'https://stringhub.invalid'},
            events:{
              onReady:function(){ post({type:'ready',duration:player.getDuration()}); },
              onStateChange:function(e){ post({type:'state',state:e.data}); watch(); },
              onPlaybackRateChange:function(e){ post({type:'rate',rate:e.data}); },
              onError:function(e){ post({type:'error',code:e.data}); }
            }});
        }
        function watch(){
          if(timer){ clearInterval(timer); timer=null; }
          if(loop && player && player.getPlayerState()==1){
            timer=setInterval(function(){
              var t=player.getCurrentTime();
              if(t>=loop[1] || t<loop[0]-0.75){ player.seekTo(loop[0],true); }
            },100);
          }
        }
        function hubLoop(a,b,rate){
          loop=(a===null)?null:[a,b];
          if(rate){ player.setPlaybackRate(rate); }
          if(loop){ player.seekTo(a,true); player.playVideo(); }
          watch();
        }
        function hubRate(r){ if(player){ player.setPlaybackRate(r); } }
        function hubPlay(){ if(player){ player.playVideo(); } }
        function hubPause(){ if(player){ player.pauseVideo(); } }
        function hubSeek(t){ if(player){ player.seekTo(t,true); } }
        function hubTime(){ return player ? player.getCurrentTime() : 0; }
        </script>
        <script src="https://www.youtube.com/iframe_api"></script>
        </body></html>
        """
    }

    func load(id: String, in web: WKWebView) {
        self.web = web
        videoID = id
        phase = .loading
        playing = false
        web.loadHTMLString(html(for: id), baseURL: Self.base)
    }

    nonisolated func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        MainActor.assumeIsolated { self.handle(m.body as? [String: Any] ?? [:]) }
    }

    private func handle(_ b: [String: Any]) {
        switch b["type"] as? String {
        case "ready":
            phase = .ready
            duration = b["duration"] as? Double ?? 0
            if speed != 1 { call("hubRate(\(speed))") }
        case "state":
            playing = (b["state"] as? Int) == 1
        case "rate":
            if let r = b["rate"] as? Double { speed = r }
        case "error":
            let code = b["code"] as? Int ?? 0
            phase = .failed(Self.describe(code))
        default: break
        }
    }

    static func describe(_ code: Int) -> String {
        switch code {
        case 2: "YouTube rejected the video id."
        case 5: "This video cannot play in the embedded player."
        case 100: "The video was removed or is private. Your notes and segments are kept."
        case 101, 150: "The owner does not allow this video to be embedded. Your notes and segments are kept."
        case 152, 153: "YouTube refused the player configuration (error \(code))."
        default: "The video could not play (YouTube error \(code))."
        }
    }

    func call(_ js: String) { web?.evaluateJavaScript(js, completionHandler: nil) }

    func time() async -> Double {
        guard let web else { return 0 }
        return (try? await web.evaluateJavaScript("hubTime()") as? Double) ?? 0
    }

    func togglePlay() { call(playing ? "hubPause()" : "hubPlay()") }
    func pause() { call("hubPause()") }

    func play(_ s: VideoSegment, repeating: Bool) {
        speed = s.speed
        if repeating {
            loop = (s.start, s.end)
            call("hubLoop(\(s.start),\(s.end),\(s.speed))")
        } else {
            loop = nil
            call("hubLoop(null,null,\(s.speed)); hubSeek(\(s.start)); hubPlay()")
        }
    }

    func stopLoop() {
        loop = nil
        call("hubLoop(null,null,0)")
    }

    func setSpeed(_ r: Double) {
        speed = min(2, max(0.25, r))
        call("hubRate(\(speed))")
    }
}

/// The player rectangle: at least 200 × 200 px, 16:9, and nothing is ever drawn over it. While the
/// ⌘K panel or the block card is up, the video pauses and the web view is hidden instead of covered.
struct YouTubePlayer: NSViewRepresentable {
    let id: String
    let controller: YouTubeController
    let hidden: Bool

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(controller, name: "hub")
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.websiteDataStore = .default()
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.setValue(false, forKey: "drawsBackground")
        v.allowsMagnification = false
        controller.load(id: id, in: v)
        return v
    }

    func updateNSView(_ v: WKWebView, context: Context) {
        if controller.videoID != id { controller.load(id: id, in: v) }
        if hidden && !v.isHidden { controller.pause() }
        v.isHidden = hidden
    }

    static func dismantleNSView(_ v: WKWebView, coordinator: ()) {
        v.configuration.userContentController.removeScriptMessageHandler(forName: "hub")
        v.loadHTMLString("", baseURL: nil)
    }
}

/// A saved video: player on top, saved segments below (play, repeat, speed), then notes and the playlist.
struct VideoPage: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(SessionStore.self) private var s
    let path: String
    let segment: String?
    @State private var video: VideoFile?
    @State private var yt = YouTubeController()
    @State private var markStart: Double?
    @State private var newName = ""
    @State private var repeating = true

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            if let v = video, let id = youtubeId(url: v.url) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        playerArea(id)
                        controls
                        Hairline()
                        segments(v)
                        if !v.notes.isEmpty {
                            Text(v.notes).font(.hub(TypeScale.body)).frame(maxWidth: 640, alignment: .leading).padding(16)
                        }
                        if let pl = lib.playlist { playlist(pl) }
                    }
                }
            } else if video != nil {
                Text("This file has no YouTube link (url: in its frontmatter).").font(.hub(TypeScale.body)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear
            }
        }
        .background(Tokens.surfaceCanvas.color)
        .task(id: "\(path)-\(lib.version)") { load() }
        .onChange(of: yt.phase) { if yt.phase == .ready { autoplaySegment() } }
        .onChange(of: yt.playing) { s.isVideoPlaying = yt.playing; if yt.playing { s.videoStarted() } }
        .onDisappear { s.isVideoPlaying = false }
    }

    private func load() {
        video = try? lib.store?.video(path: path)
    }

    private func autoplaySegment() {
        guard let name = segment, let seg = video?.segments.first(where: { $0.name == name }) else { return }
        yt.play(seg, repeating: true)
    }

    private var header: some View {
        HStack(spacing: 10) {
            HubIcon("play.rectangle", size: 17, filled: true)
                .foregroundStyle(Tokens.hueVideos.color)
            Text(video?.title ?? lib.titleOf(path)).font(.hub(TypeScale.body, .semibold)).lineLimit(1)
            if let c = video?.channel {
                Text(c)
                    .font(.ui(12, .medium))
                    .foregroundStyle(Tokens.hueVideos.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Tokens.washVideos.color, in: Capsule())
                    .lineLimit(1)
            }
            Spacer()
            IconButton(symbol: "square.and.pencil", label: "Edit notes and segments in the file") { NSWorkspace.shared.open(lib.url(path)) }
            if let u = video.flatMap({ URL(string: $0.url) }) {
                IconButton(symbol: "safari", label: "Open on YouTube") { NSWorkspace.shared.open(u) }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: Metrics.headerStrip)
        .background(Tokens.surfacePanel.color.opacity(0.55))
    }

    @ViewBuilder private func playerArea(_ id: String) -> some View {
        let covered = lib.showSearch || s.card != nil
        ZStack {
            Color.black
            YouTubePlayer(id: id, controller: yt, hidden: covered)
            if case .failed(let msg) = yt.phase {
                // Shown instead of the player (the web view is empty), never over a playing video.
                Text(msg).font(.hub(TypeScale.body)).foregroundStyle(.white).multilineTextAlignment(.center).padding(24)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(minWidth: 356, minHeight: 200)
        .frame(maxWidth: 1280)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("YouTube player")
    }

    private var controls: some View {
        HStack(spacing: 6) {
            IconButton(symbol: yt.playing ? "pause.fill" : "play.fill", label: yt.playing ? "Pause" : "Play") { yt.togglePlay() }
            Hairline(vertical: true).frame(height: 20)
            IconButton(symbol: "minus", label: "Slower") { yt.setSpeed(yt.speed - 0.05) }
            Text("\(Int((yt.speed * 100).rounded())) %").font(.hub(TypeScale.small, .medium)).frame(width: 48)
            IconButton(symbol: "plus", label: "Faster") { yt.setSpeed(yt.speed + 0.05) }
            Hairline(vertical: true).frame(height: 20)
            Toggle(isOn: $repeating) { HubIcon("repeat", size: 15) }
                .toggleStyle(.button)
                .help("Repeat segments")
            if yt.loop != nil {
                Button("Stop Loop") { yt.stopLoop() }
            }
            Spacer()
            Button { Task { markStart = await yt.time() } } label: {
                Label(markStart.map { "Start \(formatVideoTime(seconds: $0))" } ?? "Mark Start", systemImage: "arrow.right.to.line")
            }
            .help("Segment start at the current time")
            Button { Task { await saveSegment() } } label: { Label("Mark End", systemImage: "arrow.left.to.line") }
                .disabled(markStart == nil)
                .help("Segment end at the current time, then save it")
            TextField("Segment name", text: $newName).frame(width: 150)
        }
        .padding(.horizontal, 10)
        .frame(height: Metrics.transportBar)
        .background(Tokens.surfacePanel.color)
    }

    private func saveSegment() async {
        guard let a = markStart, var v = video else { return }
        let b = await yt.time()
        guard b > a + 0.2 else {
            s.message = "The segment end must come after its start."
            return
        }
        let name = newName.trimmingCharacters(in: .whitespaces).isEmpty ? "Segment \(v.segments.count + 1)" : newName
        v.segments.append(VideoSegment(name: name, start: a, end: b, speed: yt.speed))
        lib.write { _ = try $0.saveVideo(path: path, video: v) }
        markStart = nil
        newName = ""
        load()
    }

    private func segments(_ v: VideoFile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Saved segments").font(.hub(TypeScale.small, .medium)).foregroundStyle(Tokens.inkMuted.color)
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
            if v.segments.isEmpty {
                Text("Mark a start and an end while the video plays to save a segment.")
                    .font(.hub(TypeScale.body)).foregroundStyle(Tokens.inkMuted.color).padding(.horizontal, 16).padding(.bottom, 10)
            }
            ForEach(Array(v.segments.enumerated()), id: \.offset) { i, seg in
                let active = yt.loop.map { abs($0.start - seg.start) < 0.01 && abs($0.end - seg.end) < 0.01 } ?? false
                HStack(spacing: 12) {
                    Button { yt.play(seg, repeating: repeating) } label: {
                        HubIcon(active ? "repeat.circle.fill" : "play.circle", size: 18, filled: active)
                            .foregroundStyle(Tokens.hueVideos.color)
                    }
                    .buttonStyle(.plain)
                    .help(repeating ? "Play and repeat" : "Play")
                    Text(seg.name).font(.hub(TypeScale.body, active ? .semibold : .medium))
                    Spacer()
                    Text("\(formatVideoTime(seconds: seg.start))–\(formatVideoTime(seconds: seg.end))")
                        .font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                    Stepper("\(Int((seg.speed * 100).rounded())) %", value: Binding(get: { seg.speed }, set: { setSpeed(i, $0) }), in: 0.25...2, step: 0.05)
                        .font(.hub(TypeScale.small))
                        .fixedSize()
                    IconButton(symbol: "trash", label: "Delete segment") { delete(i) }
                }
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(active ? Tokens.washVideos.color : .clear)
                Hairline()
            }
        }
    }

    private func setSpeed(_ i: Int, _ r: Double) {
        guard var v = video, v.segments.indices.contains(i) else { return }
        v.segments[i].speed = (r * 20).rounded() / 20
        video = v
        lib.write { _ = try $0.saveVideo(path: path, video: v) }
        if yt.loop != nil { yt.setSpeed(v.segments[i].speed) }
    }

    private func delete(_ i: Int) {
        guard var v = video, v.segments.indices.contains(i) else { return }
        v.segments.remove(at: i)
        lib.write { _ = try $0.saveVideo(path: path, video: v) }
        load()
    }

    private func playlist(_ pl: Playlist) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(pl.title.isEmpty ? "Playlist" : pl.title).font(.hub(TypeScale.small, .medium)).foregroundStyle(Tokens.inkMuted.color)
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
            ForEach(pl.items, id: \.self) { item in
                Button {
                    if item.hasPrefix("http") { if let u = URL(string: item) { NSWorkspace.shared.open(u) } } else { lib.show(.video(item, segment: nil)) }
                } label: {
                    HStack {
                        HubIcon(item == path ? "speaker.wave.2" : "play.rectangle", size: 15).frame(width: 20)
                        Text(item.hasPrefix("http") ? item : lib.titleOf(item)).font(.hub(TypeScale.body, item == path ? .semibold : .regular)).lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
