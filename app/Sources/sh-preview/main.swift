import AppKit
import PDFKit
import StringHubDesign
import StringHubKit
import StringHubUI
import SwiftUI

// Renders the player screens offscreen to PNG (light and dark) for the design handoff.
// usage: sh-preview <out-dir> <song.gpx> [seconds]

@MainActor
func render(_ name: String, dark: Bool, size: CGSize, out: URL, store: HubStore, right: Bool = false, setup: ((SessionStore) -> Void)? = nil,
            library: ((LibraryModel) -> Void)? = nil, settle: (() -> Void)? = nil) {
    UserDefaults.standard.set(right, forKey: "showRightColumn")
    let session = SessionStore(hub: store, audio: false)
    session.setDataFolder(scratch)
    let lib = LibraryModel(session: session, indexURL: scratch.appendingPathComponent(".index/library.sqlite"))
    lib.refreshNow()
    if let u = store.fileURL { lib.showTab(u) }
    setup?(session)
    library?(lib)
    let host = NSHostingView(rootView: RootView().environment(store).environment(session).environment(lib))
    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = host.appearance
    window.contentView = host
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    // Let SwiftUI and the canvas lay out (several run-loop turns for updateNSView + relayout).
    for _ in 0..<6 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)); host.layoutSubtreeIfNeeded() }
    settle?()
    for _ in 0..<4 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    // cacheDisplay skips bare CALayers (cursor, loop); composite the layer tree on top.
    if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        overlayLayers(of: host, in: ctx.cgContext, root: host)
        NSGraphicsContext.restoreGraphicsState()
    }
    let file = out.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
    try! rep.representation(using: .png, properties: [:])!.write(to: file)
    print(file.path)
    window.contentView = nil
}

/// Draws sublayers that are not view-backing layers (the cursor band/line and loop rects).
@MainActor
func overlayLayers(of view: NSView, in ctx: CGContext, root: NSView) {
    if let layer = view.layer {
        let backing = Set(view.subviews.compactMap { $0.layer.map(ObjectIdentifier.init) })
        for sub in layer.sublayers ?? [] where !backing.contains(ObjectIdentifier(sub)) && !sub.isHidden && sub.opacity > 0 {
            guard view.className.contains("TabDocumentView") else { continue }
            let r = view.convert(sub.frame, to: root)
            let flipped = CGRect(x: r.minX, y: root.bounds.height - r.maxY, width: r.width, height: r.height)
            let visible = view.visibleRect
            guard visible.intersects(sub.frame) else { continue }
            ctx.saveGState()
            let clip = view.convert(visible, to: root)
            ctx.clip(to: CGRect(x: clip.minX, y: root.bounds.height - clip.maxY, width: clip.width, height: clip.height))
            if let bg = sub.backgroundColor {
                ctx.setFillColor(bg.copy(alpha: bg.alpha * CGFloat(sub.opacity)) ?? bg)
                ctx.fill(flipped)
            }
            ctx.restoreGState()
        }
    }
    for v in view.subviews where !v.isHidden { overlayLayers(of: v, in: ctx, root: root) }
}

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: sh-preview <out-dir> <song.gpx> [seconds]")
    exit(2)
}
let out = URL(fileURLWithPath: args[1])
let song = URL(fileURLWithPath: args[2])
let at = args.count > 3 ? Double(args[3]) ?? 20 : 20
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
// The preview never touches the user's data folder or index: it uses a scratch folder.
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("sh-preview-data", isDirectory: true)

/// A small library to render: a routine, a method PDF with an outline, a video, journal lines.
func seedLibrary(song: URL) {
    let fm = FileManager.default
    try? fm.removeItem(at: scratch)
    func put(_ rel: String, _ text: String) {
        let u = scratch.appendingPathComponent(rel)
        try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: u, atomically: true, encoding: .utf8)
    }
    // A short plucked-note WAV so the Audio page has a real waveform, and an empty folder.
    let audioDir = scratch.appendingPathComponent("Audio/Book One")
    try? fm.createDirectory(at: audioDir, withIntermediateDirectories: true)
    try? fm.createDirectory(at: scratch.appendingPathComponent("Tabs/Exercises"), withIntermediateDirectories: true)
    try? previewWAV().write(to: audioDir.appendingPathComponent("Track 01.wav"))
    let tab = "Tabs/Progressive/\(song.lastPathComponent)"
    try? fm.createDirectory(at: scratch.appendingPathComponent("Tabs/Progressive"), withIntermediateDirectories: true)
    try? fm.copyItem(at: song, to: scratch.appendingPathComponent(tab))
    seedJournal(put)
    put("Techniques.md", """
    # Techniques

    Where each technique is taught. Every `## heading` becomes a tag on the chapters linked under it.

    ## Legato

    - [[Methods/Speed Mechanics.pdf#p=3|Speed Mechanics › Hammer-ons and pull-offs]]
    - [[Methods/Speed Mechanics.pdf#p=7|Speed Mechanics › Three-note-per-string runs]]

    ## Odd meters

    1. Count **7/8** as 2 + 2 + 3 before playing it.
    2. Then try the [LilyPond etude](Tabs/Progressive/\(song.lastPathComponent)).

    > Slow is smooth, smooth is fast.

    - [ ] Clean at 120 bpm
    - [x] Clean at 100 bpm

    | Exercise | Start | Goal |
    | --- | --- | --- |
    | Spider | 80 | 140 |
    | Legato runs | 70 | 120 |
    """)
    put("Routines/Daily technique.md", """
    ---
    title: Daily technique
    tags: [technique, speed]
    ---
    1. Warm-up, chromatic 1-2-3-4 · 10 min · 80 bpm
    2. Spider exercise · 15 min · [[Methods/Speed Mechanics.pdf#p=2]] · 100 bpm
    3. Verse riff · 20 min · [[\(tab)]] · bars 5-8 · 90 bpm · palm mute even
    4. Sweep segment · 10 min · [[Videos/Sweep lesson.md#Arpeggio run]]
    5. Free improvisation · 15 min

    """)
    put("Videos/Sweep lesson.md", """
    ---
    url: https://www.youtube.com/watch?v=dQw4w9WgXcQ
    title: Sweep lesson
    channel: A teacher
    tags: [sweep]
    ---
    # Sweep lesson

    ## Segments

    - Arpeggio run · 01:14.2–01:48.0 · 75%

    """)
    put("Journal/2026-12-07.md", "---\ndate: 2026-12-07\n---\n# Journal · December 7, 2026\n\n- 18:00 · Spider exercise · 25 min · 96 bpm · clean 4/5\n")
    // A three-page PDF with an outline.
    let pdfURL = scratch.appendingPathComponent("Methods/Speed Mechanics.pdf")
    try? fm.createDirectory(at: pdfURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    if let ctx = CGContext(pdfURL as CFURL, mediaBox: &box, nil) {
        for (i, title) in ["Speed Mechanics", "Chapter 1 · Economy of motion", "Chapter 2 · Spider exercises"].enumerated() {
            ctx.beginPDFPage(nil)
            let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ns
            (title as NSString).draw(at: CGPoint(x: 72, y: 700), withAttributes: [.font: NSFont.systemFont(ofSize: i == 0 ? 36 : 22, weight: .semibold)])
            for l in 0..<6 {
                let y = 560 - CGFloat(l) * 12
                NSBezierPath.strokeLine(from: CGPoint(x: 72, y: y), to: CGPoint(x: 540, y: y))
            }
            ("Exercise \(i + 1): 1-2-3-4 across all strings, then reverse." as NSString).draw(at: CGPoint(x: 72, y: 600), withAttributes: [.font: NSFont.systemFont(ofSize: 13)])
            NSGraphicsContext.restoreGraphicsState()
            ctx.endPDFPage()
        }
        // Outline written by Core Graphics (PDFKit does not save a newly set outline).
        let kids: [[String: Any]] = [["Title": "Economy of motion", "Destination": 2], ["Title": "Spider exercises", "Destination": 3]]
        CGPDFContextSetOutline(ctx, ["Children": kids] as CFDictionary)
        ctx.closePDF()
    }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let size = CGSize(width: 1280, height: 820)
    if let index = args.firstIndex(of: "--theme") {
        guard args.indices.contains(index + 1) else { fatalError("--theme needs a finish name or all") }
        let name = args[index + 1]
        let themes = name == "all" ? StudioTheme.allCases : StudioTheme.allCases.filter { $0.rawValue == name }
        guard !themes.isEmpty else { fatalError("Unknown finish: " + name) }
        seedLibrary(song: song)
        for theme in themes {
            var choice = ThemePreferences.shared.choice
            choice.fixed = theme
            ThemePreferences.shared.apply(choice, persist: false)
            let hub = HubStore(audioEnabled: false)
            hub.openNow(song)
            render(theme.rawValue + "-home", dark: theme.isDark, size: size, out: out, store: hub, library: { $0.show(.today) })
            render(theme.rawValue + "-player", dark: theme.isDark, size: size, out: out, store: hub)
            render(theme.rawValue + "-polymeter", dark: theme.isDark, size: size, out: out, store: hub, setup: {
                $0.metronome.load(Polyrhythm(a: 3, b: 2))
            }, library: { $0.show(.metronome) })
            render(theme.rawValue + "-statistics", dark: theme.isDark, size: size, out: out, store: hub, library: { $0.show(.stats) })
            guard args.contains("--full") else { continue }
            let t = theme.rawValue
            render(t + "-tabs", dark: theme.isDark, size: size, out: out, store: hub, library: { $0.section = .tabs; $0.show(.browse(.tabs)) })
            render(t + "-audio", dark: theme.isDark, size: size, out: out, store: hub, library: { $0.section = .audio; $0.show(.audio("Audio/Book One/Track 01.wav")) })
            render(t + "-tuner", dark: theme.isDark, size: size, out: out, store: hub, library: { $0.show(.tuner) })
            render(t + "-fretboard", dark: theme.isDark, size: size, out: out, store: hub, library: { $0.show(.fretboard) })
            render(t + "-routine", dark: theme.isDark, size: size, out: out, store: hub, library: { l in
                l.section = .routines
                l.show(.routine("Routines/Daily technique.md"))
            })
            render(t + "-shelf", dark: theme.isDark, size: size, out: out, store: hub, library: { $0.show(.shelf) })
            render(t + "-notes", dark: theme.isDark, size: size, out: out, store: hub, library: { $0.show(.markdown("Techniques.md")) })
        }
        return
    }
    if args.contains("--ads") {
        // Real stills for the launch page and ads: demo data only, two finishes, a larger window.
        seedLibrary(song: song)
        let big = CGSize(width: 1600, height: 1000)
        for theme in [StudioTheme.allCases.first { !$0.isDark }!, StudioTheme.allCases.first { $0.isDark }!] {
            var choice = ThemePreferences.shared.choice
            choice.fixed = theme
            ThemePreferences.shared.apply(choice, persist: false)
            let hub = HubStore(audioEnabled: false)
            hub.openNow(song)
            let t = "ad-" + (theme.isDark ? "dark" : "light")
            render(t + "-home", dark: theme.isDark, size: big, out: out, store: hub, library: { $0.show(.today) })
            render(t + "-player", dark: theme.isDark, size: big, out: out, store: hub)
            render(t + "-polymeter", dark: theme.isDark, size: big, out: out, store: hub, setup: {
                $0.metronome.load(Polyrhythm(a: 3, b: 2))
            }, library: { $0.show(.metronome) })
            render(t + "-statistics", dark: theme.isDark, size: big, out: out, store: hub, library: { $0.show(.stats) })
            render(t + "-fretboard", dark: theme.isDark, size: big, out: out, store: hub, library: { $0.show(.fretboard) })
            render(t + "-routine", dark: theme.isDark, size: big, out: out, store: hub, library: { l in
                l.section = .routines
                l.show(.routine("Routines/Daily technique.md"))
            })
            let d = UserDefaults.standard
            for (tab, root, extra) in [("Chords", 0, "theory.chord=maj7"), ("Scales", 9, "theory.scale=minpent"),
                                       ("Modes", 9, "theory.mode=Dorian"), ("Piano", 2, "theory.chord=m7")] {
                d.set(tab, forKey: "theory.tab")
                d.set(root, forKey: "theory.root")
                let kv = extra.split(separator: "=").map(String.init)
                d.set(kv[1], forKey: kv[0])
                render(t + "-" + tab.lowercased(), dark: theme.isDark, size: big, out: out, store: hub, library: { $0.show(.theory) })
            }
        }
        return
    }
    if args.contains("--fretboard") {
        let defaults = UserDefaults.standard
        let priorFolder = defaults.object(forKey: SessionStore.dataFolderKey)
        defer { defaults.set(priorFolder, forKey: SessionStore.dataFolderKey) }
        let data = out.appendingPathComponent(".preview-data-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: data) }
        for dark in [false, true] {
            for phase in ["prepare", "play", "review", "name", "every", "tab", "staff"] {
                let hub = HubStore(audioEnabled: false)
                let session = SessionStore(hub: hub, audio: false)
                session.setDataFolder(data)
                let scheme: ColorScheme = dark ? .dark : .light
                let content = FretboardHandoffScreen(phase: phase).environment(session)
                    .frame(width: 1240, height: 1180)
                    .foregroundStyle(Tokens.inkPrimary.color).background(Tokens.surfaceCanvas.color)
                    .environment(\.colorScheme, scheme)
                let host = NSHostingView(rootView: content)
                let bounds = NSRect(x: 0, y: 0, width: 1240, height: 1180)
                let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                host.frame = bounds
                for _ in 0..<8 {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                    host.layoutSubtreeIfNeeded()
                }
                let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: rep)
                let url = out.appendingPathComponent("fretboard-\(phase)-\(dark ? "dark" : "light").png")
                try! rep.representation(using: .png, properties: [:])!.write(to: url)
                window.contentView = nil
            }
        }
        return
    }
    // First run: an empty data folder, so Home shows how to bring files in.
    try? FileManager.default.removeItem(at: scratch)
    try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    for dark in [false, true] {
        render("00-welcome", dark: dark, size: size, out: out, store: HubStore(audioEnabled: false), library: { $0.show(.today) })
    }
    seedLibrary(song: song)
    for dark in [false, true] {
        let empty = HubStore(audioEnabled: false)
        render("01-empty", dark: dark, size: size, out: out, store: empty)

        let ready = HubStore(audioEnabled: false)
        ready.openNow(song)
        render("02-player", dark: dark, size: size, out: out, store: ready, settle: {
            ready.seek(at)
        })

        let loop = HubStore(audioEnabled: false)
        loop.openNow(song)
        loop.seek(at)
        loop.markLoopStart()
        loop.seek(at + 6)
        loop.markLoopEnd()
        loop.toggleMute(min(1, loop.muted.count - 1))
        loop.mode = .line
        render("03-line-loop", dark: dark, size: size, out: out, store: loop, settle: { loop.seek(at + 3) })

        let bad = HubStore(audioEnabled: false)
        bad.openNow(URL(fileURLWithPath: "/dev/null"))
        render("04-error", dark: dark, size: size, out: out, store: bad)

        let practice = HubStore(audioEnabled: false)
        practice.openNow(song)
        render("05-session-notebook", dark: dark, size: size, out: out, store: practice, right: true, setup: { s in
            _ = try? s.journal.addReminder(text: "Bring the solo up to 120 bpm", resource: practice.info?.title, date: s.today)
            s.startGuided([BlockSpec(title: "Warm-up", minutes: 10, resource: nil), BlockSpec(title: "Repertoire", minutes: 30, resource: practice.info?.title)])
        }, settle: { practice.seek(at) })

        let home = HubStore(audioEnabled: false)
        render("06-home", dark: dark, size: size, out: out, store: home, setup: { s in
            _ = try? s.journal.append(date: s.today, entry: JournalEntry(time: "09:30", resource: "Warm-up, chromatic 1-2-3-4", minutes: 20, bpm: 84, rating: 4, note: nil))
            _ = try? s.journal.addReminder(text: "Verse riff: keep the palm mute even", resource: "Verse riff", date: s.today)
        }, library: { $0.show(.today) })

        render("07-search", dark: dark, size: size, out: out, store: HubStore(audioEnabled: false), library: { l in
            l.show(.today)
            l.showSearch = true
        }, settle: {
            // Type into the ⌘K field.
            if let w = NSApp.windows.last, let tv = w.firstResponder as? NSTextView { tv.insertText("sp", replacementRange: NSRange(location: NSNotFound, length: 0)) }
        })

        render("08-shelf", dark: dark, size: size, out: out, store: HubStore(audioEnabled: false), library: { l in
            l.section = .methods
            l.show(.shelf)
        })

        let both = HubStore(audioEnabled: false)
        both.openNow(scratch.appendingPathComponent("Tabs/Progressive/\(song.lastPathComponent)"))
        render("09-split-method-tab", dark: dark, size: size, out: out, store: both, library: { l in
            l.show(.method("Methods/Speed Mechanics.pdf", page: 3))
            l.split = .tab("Tabs/Progressive/\(song.lastPathComponent)")
            l.leftResource = true
        }, settle: { both.seek(at) })

        render("15-statistics", dark: dark, size: size, out: out, store: HubStore(audioEnabled: false), library: { l in
            l.section = .stats
            l.show(.stats)
        })
        render("11-markdown", dark: dark, size: size, out: out, store: HubStore(audioEnabled: false), library: { l in
            l.show(.markdown("Techniques.md"))
        })
        render("12-tuner", dark: dark, size: size, out: out, store: HubStore(audioEnabled: false), library: { l in
            l.show(.tuner)
        })
        render("13-polymeter", dark: dark, size: size, out: out, store: HubStore(audioEnabled: false), setup: { s in
            s.metronome.load(Polyrhythm(a: 3, b: 2))
        }, library: { l in
            l.show(.metronome)
        })
        render("10-routine", dark: dark, size: size, out: out, store: HubStore(audioEnabled: false), library: { l in
            l.section = .routines
            l.startRoutine("Routines/Daily technique.md")
            l.show(.routine("Routines/Daily technique.md"))
        })
        render("14-browse-tabs", dark: dark, size: size, out: out, store: HubStore(audioEnabled: false), library: { l in
            l.section = .tabs
            l.show(.browse(.tabs))
        })
    }
}


/// Four seconds of decaying plucks, 16-bit mono at 22.05 kHz.
func previewWAV() -> Data {
    let rate = 22050, n = rate * 4
    var pcm = Data(capacity: n * 2)
    for i in 0..<n {
        let t = Double(i) / Double(rate)
        let beat = t.truncatingRemainder(dividingBy: 0.5)
        let v = sin(2 * .pi * (220 + 55 * Double(Int(t / 0.5) % 4)) * t) * exp(-beat * 6) * 0.8
        var x = Int16(v * 32767).littleEndian
        pcm.append(Data(bytes: &x, count: 2))
    }
    var d = Data("RIFF".utf8)
    func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
    func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
    u32(36 + pcm.count); d.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
    d.append(Data("data".utf8)); u32(pcm.count); d.append(pcm)
    return d
}

/// Eight weeks of believable practice lines so Statistics has something to draw. Deterministic.
func seedJournal(_ put: (String, String) -> Void) {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
    var seed: UInt64 = 7
    func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
    let pieces = [("Spider exercise", 80), ("Chromatic 1-2-4-3", 92), ("Alternate picking", 100), ("Legato runs", 0), ("Song work", 0), ("Sweep picking", 70)]
    for back in 0..<56 {
        if rnd(10) < 3 { continue }
        let day = Calendar.current.date(byAdding: .day, value: -back, to: Date())!
        var body = "---\ndate: \(f.string(from: day))\n---\n# Journal\n\n"
        let hour = [8, 13, 19, 21][rnd(4)]
        for i in 0..<(2 + rnd(3)) {
            let (name, base) = pieces[rnd(pieces.count)]
            let bpm = base > 0 ? " · \(base + (56 - back) / 4 + rnd(3)) bpm" : ""
            body += "- \(String(format: "%02d", hour)):\(String(format: "%02d", i * 12)) · \(name) · \(5 + rnd(16)) min\(bpm) · clean \(3 + rnd(3))/5\n"
        }
        put("Journal/\(f.string(from: day)).md", body)
    }
}
