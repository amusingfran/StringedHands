import AppKit
import AudioCore
import StringHubDesign
import StringHubKit
import SwiftUI

/// Settings (⌘,), 600 pt: Practice, Audio, Display, Library and Controls.
public struct SettingsView: View {
    public init() {}
    public var body: some View {
        TabView {
            PracticeSettings().tabItem { Label("Practice", systemImage: "timer") }
            AudioSettings().tabItem { Label("Audio", systemImage: "hifispeaker") }
            AppearanceSettings().tabItem { Label("Appearance", systemImage: "paintpalette") }
            DisplaySettings().tabItem { Label("Display", systemImage: "eye") }
            LibrarySettings().tabItem { Label("Library", systemImage: "books.vertical") }
            ControlsSettings().tabItem { Label("Controls", systemImage: "keyboard") }
            AssistantSettings().tabItem { Label("Assistant", systemImage: "sparkles") }
        }
        .frame(width: 600)
        .font(.hub(TypeScale.small))
    }
}

/// Saved output choice, re-applied at launch (the Rust host does not persist it).
public enum OutputChoice {
    static let uidKey = "outputUID"
    static let channelKey = "outputFirstChannel"

    public static func restore() {
        let d = UserDefaults.standard
        setOutput(uid: d.string(forKey: uidKey), firstChannel: UInt16(d.integer(forKey: channelKey)))
    }
}

private struct AudioSettings: View {
    @Environment(SessionStore.self) private var s
    @AppStorage(OutputChoice.uidKey) private var outputUID = ""
    @AppStorage(OutputChoice.channelKey) private var firstChannel = 0
    @State private var outputs: [OutputInfo] = []
    @State private var diag: Diagnostics?
    @State private var checking = false

    private var current: OutputInfo? {
        outputUID.isEmpty ? outputs.first(where: \.isDefault) : outputs.first { $0.uid == outputUID }
    }

    var body: some View {
        let devices = s.tuner.devices
        Form {
            Section("Output") {
                Picker("Device", selection: $outputUID) {
                    Text("System default").tag("")
                    ForEach(outputs, id: \.uid) { o in Text(o.name).tag(o.uid) }
                    if !outputUID.isEmpty && !outputs.contains(where: { $0.uid == outputUID }) {
                        Text("\(outputUID) (disconnected)").tag(outputUID)
                    }
                }
                let ch = Int(current?.channels ?? 2)
                Picker("Channels", selection: $firstChannel) {
                    ForEach(Array(stride(from: 0, to: max(ch, 2), by: 2)), id: \.self) { c in
                        Text(ch - c >= 2 ? "\(c + 1)/\(c + 2)" : "\(c + 1)").tag(c)
                    }
                }
                LabeledContent("Format") {
                    Text(current.map { "\($0.channels) ch · \($0.sampleRate) Hz" } ?? "—").monospacedDigit()
                }
                LabeledContent("Output latency") {
                    Text(diag.flatMap { $0.bufferFrames > 0 ? String(format: "%.1f ms · %d-sample buffer", $0.outputLatencyMs, $0.bufferFrames) : nil } ?? "Measured while the metronome plays")
                        .monospacedDigit()
                }
                if diag?.bluetooth == true {
                    Label("Bluetooth output: the click arrives late. Use wired headphones or the interface for timing work.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Tokens.statusWarn.color)
                }
                LabeledContent("Guitar sounds") {
                    switch s.hub.soundFonts.state {
                    case .ready: Text("Realistic and Light installed")
                    case .missing: Button("Download (\(SoundFonts.totalMegabytes) MB)") { s.hub.downloadSounds() }
                    case .downloading(let f): Text("Downloading… \(Int(f * 100)) %").monospacedDigit()
                    case .failed(let why):
                        HStack {
                            Text("Download failed: \(why)").foregroundStyle(Tokens.statusWarn.color).lineLimit(1)
                            Button("Retry") { s.hub.downloadSounds() }
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button("Test sound", systemImage: "speaker.wave.2") { playTestTone() }
                }
            }
            Section("Input (tuner and recorder)") {
                Picker("Device", selection: Binding(get: { devices.activeInput?.uid ?? "" }, set: { devices.selectInput(uid: $0) })) {
                    if devices.inputs.isEmpty { Text("No inputs").tag("") }
                    ForEach(devices.inputs, id: \.uid) { d in Text(d.name).tag(d.uid) }
                }
                Picker("Channel", selection: Binding(get: { devices.channel }, set: { devices.selectChannel($0) })) {
                    ForEach(devices.channelChoices, id: \.self) { c in Text("\(c + 1)").tag(c) }
                }
                if devices.activeInput?.isBluetooth == true {
                    Label("Bluetooth microphone: while the tuner or recorder listens, the headset switches to call quality and all audio, music included, sounds muffled. Use the interface or the built-in mic.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Tokens.statusWarn.color)
                }
                if devices.isUsingFallback {
                    Label("The saved input is not connected; using the default.", systemImage: "exclamationmark.triangle").foregroundStyle(Tokens.statusWarn.color)
                }
                LabeledContent("Level") {
                    HStack {
                        if checking { LevelMeter(tuner: s.tuner).frame(width: 180, height: 14) }
                        Button(checking ? "Stop" : "Check level") {
                            checking.toggle()
                            if checking { s.acquireInput("settings") } else { s.releaseInput("settings") }
                        }
                    }
                }
                if s.tuner.permission == .denied {
                    Label("No microphone access. Turn it on in System Settings › Privacy & Security › Microphone.", systemImage: "mic.slash")
                        .foregroundStyle(Tokens.statusWarn.color)
                }
            }
            Section("Data") {
                LabeledContent("Folder") {
                    HStack {
                        Text(s.dataFolder.path(percentEncoded: false)).lineLimit(1).truncationMode(.middle)
                            .help("Journal, reminders, notes (Markdown) and recordings (WAV) live here.")
                        Button("Change…", action: chooseFolder)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 560)
        .onAppear {
            outputs = listOutputs()
            diag = s.metronome.diagnostics()
        }
        .onDisappear { if checking { s.releaseInput("settings"); checking = false } }
        .onChange(of: outputUID) { _, _ in firstChannel = 0; apply() }
        .onChange(of: firstChannel) { _, _ in apply() }
        // No polling: a timer here kept Core Audio busy even after Settings closed. Refresh when the
        // window comes forward or the device list changes.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            outputs = listOutputs()
            diag = s.metronome.diagnostics()
        }
        .onChange(of: devices.inputs.map(\.uid)) { _, _ in outputs = listOutputs() }
    }

    private func apply() { setOutput(uid: outputUID.isEmpty ? nil : outputUID, firstChannel: UInt16(firstChannel)) }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = s.dataFolder
        p.prompt = "Use This Folder"
        if p.runModal() == .OK, let url = p.url { s.setDataFolder(url) }
    }
}

/// How the session clock behaves on its own.
private struct PracticeSettings: View {
    @AppStorage(SessionStore.idleMinutesKey) private var idle = 5

    var body: some View {
        Form {
            Section {
                Picker("Pause session timer after", selection: $idle) {
                    Text("Never").tag(0)
                    ForEach([2, 5, 10, 15, 30], id: \.self) { m in Text("\(m) minutes idle").tag(m) }
                }
            } header: {
                Text("Idle")
            } footer: {
                Text("Idle means nothing plays (tab, metronome, video, recording) and you don’t touch Stringed Hands. The idle minutes are taken back out of the clock and the journal; any key or click resumes.")
                    .foregroundStyle(Tokens.inkMuted.color)
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 240)
    }
}

/// Where methods come from besides the data folder: a Calibre library, read only.
private struct LibrarySettings: View {
    @Environment(LibraryModel.self) private var lib
    @State private var tags = ""

    var body: some View {
        Form {
            Section {
                LabeledContent("Calibre library") {
                    HStack {
                        Text(lib.calibre.root ?? "Not used").lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(lib.calibre.root == nil ? Tokens.inkMuted.color : Tokens.inkPrimary.color)
                        Button("Choose…", action: choose)
                        if lib.calibre.root != nil {
                            Button("Stop using") { lib.setCalibre(root: nil, tags: lib.calibre.tags) }
                        }
                    }
                }
                LabeledContent("Books with any of these tags") {
                    TextField("", text: $tags, prompt: Text("empty: every book"))
                        .onSubmit(applyTags)
                        .frame(width: 300)
                }
                if let e = lib.calibreError {
                    Label("Could not read the Calibre library: \(e)", systemImage: "exclamationmark.triangle").foregroundStyle(Tokens.statusWarn.color)
                } else if lib.calibre.root != nil {
                    Text(lib.scanning ? "Reading…" : "\(lib.calibreBooks) book\(lib.calibreBooks == 1 ? "" : "s") in Methods.")
                        .foregroundStyle(Tokens.inkMuted.color)
                }
            } header: {
                Text("Calibre")
            } footer: {
                Text("Stringed Hands only reads Calibre: tags you add here go to Tags.md and marked exercises to Methods/Calibre in your data folder. PDF is used when a book has it, then EPUB.")
                    .foregroundStyle(Tokens.inkMuted.color)
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 300)
        .onAppear { tags = lib.calibre.tags.joined(separator: ", ") }
        .onChange(of: lib.calibre.tags) { _, t in tags = t.joined(separator: ", ") }
    }

    private func applyTags() {
        let list = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        lib.setCalibre(root: lib.calibre.root, tags: list)
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.directoryURL = lib.calibre.root.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
        p.prompt = "Use This Library"
        p.message = "Choose the folder that holds Calibre's metadata.db."
        guard p.runModal() == .OK, let url = p.url else { return }
        lib.setCalibre(root: url.path, tags: lib.calibre.tags)
    }
}

/// Notation lines (strings and bar lines) can be made lighter: a multiplier on `notation-line`.
public enum NotationPrefs {
    public static let lineOpacityKey = "notationLineOpacity"
    public static let defaultLineOpacity = 0.5
}

private struct DisplaySettings: View {
    @AppStorage(NotationPrefs.lineOpacityKey) private var lineOpacity = NotationPrefs.defaultLineOpacity

    var body: some View {
        Form {
            Section("Notation") {
                LabeledContent("Line opacity") {
                    HStack(spacing: 10) {
                        HubIcon("circle.lefthalf.filled", size: 15).foregroundStyle(Tokens.inkMuted.color)
                        Slider(value: $lineOpacity, in: 0.15...1).frame(width: 220)
                        Text("\(Int((lineOpacity * 100).rounded())) %").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                StaffSample(opacity: lineOpacity).frame(height: 70)
                HStack {
                    Spacer()
                    Button("Reset", systemImage: "arrow.uturn.backward") { lineOpacity = NotationPrefs.defaultLineOpacity }
                        .disabled(lineOpacity == NotationPrefs.defaultLineOpacity)
                }
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 300)
    }
}

/// Six strings, two bar lines and some fret numbers, drawn like the canvas does.
private struct StaffSample: View {
    let opacity: Double
    var body: some View {
        Canvas { ctx, size in
            let line = Tokens.notationLine.color.opacity(opacity)
            let top: CGFloat = 8, gap: CGFloat = 11
            for i in 0..<6 {
                var p = Path(); let y = top + CGFloat(i) * gap
                p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(line), lineWidth: 1)
            }
            for x in [0, size.width / 2, size.width - 1] {
                var p = Path(); p.move(to: CGPoint(x: x, y: top)); p.addLine(to: CGPoint(x: x, y: top + 5 * gap))
                ctx.stroke(p, with: .color(line), lineWidth: 1)
            }
            for (i, (s, f)) in [(2, "7"), (3, "9"), (1, "8"), (2, "9"), (4, "7"), (3, "5")].enumerated() {
                let pt = CGPoint(x: 30 + CGFloat(i) * (size.width - 60) / 5, y: top + CGFloat(s) * gap)
                ctx.fill(Path(CGRect(x: pt.x - 6, y: pt.y - 6, width: 12, height: 12)), with: .color(Tokens.surfaceCanvas.color))
                ctx.draw(Text(f).font(.system(size: 13, weight: .regular).monospacedDigit()).foregroundStyle(Tokens.inkPrimary.color), at: pt)
            }
        }
        .background(Tokens.surfaceCanvas.color)
        .accessibilityHidden(true)
    }
}

private struct ControlsSettings: View {
    @Environment(ControlsStore.self) private var c
    @State private var capturing: HubAction?
    @State private var monitor: Any?
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Table(HubAction.allCases) {
                TableColumn("Action") { a in Text(a.title) }
                TableColumn("Key") { a in
                    Button(capturing == a ? "Press a key…" : c.label(a)) { capture(a) }
                        .buttonStyle(.bordered)
                        .contextMenu {
                            Button("Remove Key") { c.setShortcut(nil, for: a) }
                        }
                }
                .width(150)
                TableColumn("MIDI") { a in
                    HStack {
                        if c.learning == a {
                            Label("Press the pedal or key…", systemImage: "dot.radiowaves.left.and.right").foregroundStyle(Tokens.accentPrimary.color)
                            Button { c.learning = nil } label: { HubIcon("xmark", size: 14) }.buttonStyle(.borderless).help("Cancel")
                        } else {
                            Text(c.midi[a]?.label ?? "—").foregroundStyle(c.midi[a] == nil ? Tokens.inkMuted.color : Tokens.inkPrimary.color)
                            Spacer()
                            Button { c.learning = a } label: { HubIcon("pianokeys", size: 15) }
                                .buttonStyle(.borderless).help("Learn MIDI").accessibilityLabel("Learn MIDI for \(a.title)")
                            if c.midi[a] != nil {
                                Button { c.clearMIDI(a) } label: { HubIcon("xmark.circle", size: 14) }
                                    .buttonStyle(.borderless).help("Remove MIDI").accessibilityLabel("Remove MIDI")
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 430)
            if let note { Text(note).foregroundStyle(Tokens.inkMuted.color) }
            HStack {
                Text(c.midiError ?? (c.midiSources.isEmpty ? "No MIDI devices connected." : "MIDI: " + c.midiSources.joined(separator: ", ")))
                    .foregroundStyle(Tokens.inkMuted.color).lineLimit(1)
                Spacer()
                Button("Restore default keys") { c.resetShortcuts(); note = nil }
            }
        }
        .padding(20)
        .onDisappear(perform: stopCapture)
    }

    /// Next key pressed becomes the shortcut; Esc cancels, Delete clears.
    private func capture(_ a: HubAction) {
        stopCapture()
        capturing = a
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { ev in
            defer { stopCapture() }
            if ev.keyCode == 53 { return nil }
            if ev.keyCode == 51 || ev.keyCode == 117 { c.setShortcut(nil, for: a); return nil }
            let flags = ev.modifierFlags.intersection([.command, .option, .control, .shift])
            guard var key = ev.charactersIgnoringModifiers?.lowercased(), !key.isEmpty else { return nil }
            if ev.keyCode == 36 { key = "\r" }
            let s = Shortcut(key: key, modifiers: flags)
            if let other = c.owner(of: s), other != a { note = "\(s.label) moved from “\(other.title)” to “\(a.title)”." } else { note = nil }
            c.setShortcut(s, for: a)
            return nil
        }
    }

    private func stopCapture() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        capturing = nil
    }
}

/// Connect an AI assistant (Claude Desktop, Claude Code, any MCP client) to the data folder through
/// the bundled `stringhub-mcp`. Stringed Hands never talks to the assistant itself: this only shows how.
private struct AssistantSettings: View {
    @Environment(SessionStore.self) private var s
    @State private var copied: String?

    private var server: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/stringhub-mcp").path
    }

    private var desktopJSON: String {
        """
        {
          "mcpServers": {
            "stringed-hands": {
              "command": "\(server)",
              "args": ["--data", "\(s.dataFolder.path)"]
            }
          }
        }
        """
    }

    private var claudeCode: String { "claude mcp add stringed-hands -- \"\(server)\" --data \"\(s.dataFolder.path)\"" }

    var body: some View {
        Form {
            Section {
                Text("An assistant that supports MCP can read your routines, journal and library, and write new routines when you ask. It runs on your Mac and only touches your data folder; it never deletes or replaces your files.")
                    .foregroundStyle(Tokens.inkMuted.color)
                    .fixedSize(horizontal: false, vertical: true)
                if !FileManager.default.isExecutableFile(atPath: server) {
                    Text("The server is not in this copy of Stringed Hands (it is added by scripts/make-app.sh).")
                        .foregroundStyle(Tokens.statusWarn.color)
                }
            }
            Section("Claude Desktop") {
                Text("Settings › Developer › Edit Config, then add:").foregroundStyle(Tokens.inkMuted.color)
                snippet(desktopJSON, id: "desktop")
            }
            Section("Claude Code") {
                snippet(claudeCode, id: "code")
            }
            Section {
                Text("Try: “Look at what I practised this month and make me a 45-minute routine for the weak spots.”")
                    .foregroundStyle(Tokens.inkMuted.color)
            }
        }
        .formStyle(.grouped)
    }

    private func snippet(_ text: String, id: String) -> some View {
        HStack(alignment: .top) {
            Text(text)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied == id ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = id
            }
        }
    }
}
