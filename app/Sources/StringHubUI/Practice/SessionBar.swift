import AppKit
import StringHubDesign
import StringHubKit
import SwiftUI

/// The unified macOS 26 window toolbar (DESIGN v3 §4.2):
/// - Leading: active block or current view title with a chromatic accent dot.
/// - Centre: completely clear (no `.principal` clock).
/// - Trailing: practice timer / "Start practice" cluster joined directly alongside Metronome, Tuner,
///   Recorder, Focus and Notebook, with chromatic icons.
struct SessionToolbar: ViewModifier {
    @Environment(HubStore.self) private var hub
    @Environment(SessionStore.self) private var s
    @Environment(LibraryModel.self) private var lib
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var showLeft: Bool
    @Binding var showRight: Bool
    @State private var tool: Tool?

    enum Tool: String, Identifiable { case metronome, tuner, recorder, focusApps; var id: String { rawValue } }

    private var home: Bool { lib.main == .today && lib.split == nil }

    func body(content: Content) -> some View {
        content
            .toolbar(removing: .title)
            // An opaque bar: on macOS 26 a clear one lets page titles scroll under the breadcrumb and overlap it.
            .toolbarBackground(Tokens.surfaceCanvas.color, for: .windowToolbar)
            .toolbarBackground(.visible, for: .windowToolbar)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    context.padding(.leading, 6)
                }
                .sharedBackgroundVisibility(.hidden)

                // An invisible centre item anchors the layout: without one, macOS 26 packs the
                // trailing groups next to the title instead of against the right edge.
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                    .sharedBackgroundVisibility(.hidden)

                // Group 1 (Trailing): Session clock / Start practice + Pause + Next block + Session menu
                ToolbarItemGroup(placement: .primaryAction) {
                    if let v = s.view, s.isActive {
                        Button { s.togglePause() } label: {
                            HStack(spacing: 6) {
                                HubIcon(s.isRunning ? "pause.fill" : "play.fill", size: 13, filled: true)
                                    .foregroundStyle(s.idlePaused ? Tokens.statusWarn.color : Tokens.hueRoutines.color)
                                Text(v.clockText)
                                    .font(.display(15, .semibold))
                                    .foregroundStyle(s.isRunning ? Tokens.inkPrimary.color : Tokens.inkMuted.color)
                                Text(clockCaption)
                                    .font(.hub(TypeScale.small, .medium))
                                    .foregroundStyle(s.idlePaused ? Tokens.statusWarn.color : Tokens.inkMuted.color)
                            }
                        }
                        .help(s.isRunning ? "Pause practice timer" : "Resume practice timer")
                        .accessibilityLabel("\(clockLabel), \(s.isRunning ? "pause" : "resume")")

                        if v.guided {
                            Button { s.skip() } label: {
                                HubIcon("forward.end.fill", size: 15, filled: true)
                                    .foregroundStyle(Tokens.hueRoutines.color)
                            }
                            .help("Finish this block and advance")
                            .accessibilityLabel("Next block")
                        }
                    } else {
                        Button { s.togglePause() } label: {
                            HStack(spacing: 6) {
                                HubIcon("play.fill", size: 13, filled: true)
                                    .foregroundStyle(Tokens.hueRoutines.color)
                                Text("Start practice")
                                    .font(.hub(TypeScale.small, .semibold))
                            }
                        }
                        .help("Start the practice timer: counts active minutes and logs them in today’s journal. Playing a tab, the metronome or a video starts it automatically.")
                        .accessibilityLabel("Start practice")
                    }

                    if !s.focus {
                        Menu {
                            Button("New quick routine…", systemImage: "list.bullet.rectangle") { s.showRoutine = true }
                            if let path = lib.todayRoutine {
                                Button("Start today’s routine", systemImage: "play.fill") { lib.startRoutine(path) }
                            }
                            if s.isActive {
                                Divider()
                                Button("End session", systemImage: "stop") { s.endSession() }
                            }
                        } label: {
                            // Native label only: a custom image in a toolbar Menu is sized by AppKit
                            // and turned into a giant glass blob over the content.
                            Label("Session", systemImage: "ellipsis")
                        }
                        .labelStyle(.iconOnly)
                        .menuIndicator(.hidden)
                        .help("Session options")
                        .accessibilityLabel("Session options")
                    }
                }

                ToolbarSpacer(.fixed, placement: .primaryAction)

                // Group 2 (Trailing): Chromatic practice tools (Metronome, Tuner, Recorder)
                ToolbarItemGroup(placement: .primaryAction) {
                    toolButton(.metronome) {
                        HStack(spacing: 6) {
                            MetronomePulse(store: s.metronome, reduceMotion: reduceMotion).frame(width: 6, height: 6)
                            HubIcon("metronome", size: 17, filled: s.metronome.isPlaying)
                                .foregroundStyle(Tokens.hueTools.color)
                            Text("\(s.metronome.bpm)")
                                .font(.hub(TypeScale.small, .semibold))
                                .foregroundStyle(s.metronome.isPlaying ? Tokens.hueTools.color : Tokens.inkPrimary.color)
                        }
                    }
                    .help("Metronome  ⌥⌘M")
                    .accessibilityLabel("Metronome, \(s.metronome.bpm) bpm\(s.metronome.isPlaying ? ", playing" : "")")

                    toolButton(.tuner) {
                        HubIcon("tuningfork", size: 17, filled: tool == .tuner)
                            .foregroundStyle(Tokens.hueMethods.color)
                    }
                    .help("Tuner")
                    .accessibilityLabel("Tuner")

                    toolButton(.recorder) {
                        HStack(spacing: 6) {
                            HubIcon("record.circle", size: 17, filled: s.tuner.isRecording)
                                .foregroundStyle(Tokens.statusDanger.color)
                            if s.tuner.isRecording {
                                Text("Rec")
                                    .font(.hub(TypeScale.small, .semibold))
                                    .foregroundStyle(Tokens.statusDanger.color)
                            }
                        }
                    }
                    .help("Recorder  ⌘R")
                    .accessibilityLabel(s.tuner.isRecording ? "Recording active" : "Recorder")
                }

                ToolbarSpacer(.fixed, placement: .primaryAction)

                // Group 3 (Trailing): Focus mode and right Notebook
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { toggleFocus() } label: {
                        HubIcon("scope", size: 17, filled: s.focus)
                            .foregroundStyle(s.focus ? Tokens.hueStats.color : Tokens.hueStats.color.opacity(0.85))
                    }
                    .help(s.focus ? "Leave focus  Esc" : "Focus mode  ⇧⌘F")
                    .accessibilityLabel(s.focus ? "Leave focus" : "Focus mode")
                    .popover(item: Binding(get: { tool == .focusApps ? tool : nil }, set: { tool = $0 }), arrowEdge: .bottom) { _ in
                        FocusAppsPanel { tool = nil }
                    }

                    if !home && !s.focus {
                        Button { showRight.toggle() } label: {
                            HubIcon("square.and.pencil", size: 17, filled: showRight)
                                .foregroundStyle(showRight ? Tokens.hueToday.color : Tokens.hueToday.color.opacity(0.85))
                                .overlay(alignment: .topTrailing) {
                                    if hasPendingForResource && !showRight {
                                        Circle().fill(Tokens.hueRoutines.color).frame(width: 7, height: 7).offset(x: 3, y: -2)
                                    }
                                }
                        }
                        .help(showRight ? "Hide notebook  ⌥⌘S" : "Show notebook  ⌥⌘S")
                        .accessibilityLabel(hasPendingForResource ? "Notebook, a reminder is pending" : "Notebook")
                    }
                }
            }
            .overlay(alignment: .topTrailing) { toolCard }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: tool)
            .sheet(isPresented: Binding(get: { s.showRoutine }, set: { s.showRoutine = $0 })) { RoutineSheet() }
            .onChange(of: s.requestedTool) { _, t in
                guard let t else { return }
                tool = Tool(rawValue: t)
                s.requestedTool = nil
            }
    }

    // MARK: Zones

    private var context: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(contextHue.color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(title)
                .font(.hub(TypeScale.body, .semibold))
                .lineLimit(1)
            if !s.focus, s.isActive, let n = s.view?.nextTitle {
                Text("Next: \(n)")
                    .lineLimit(1)
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .accessibilityLabel("Next: \(n)")
            }
        }
        .fixedSize()
    }

    private var contextHue: Token {
        if let v = s.view, v.guided, s.isActive { return Tokens.hueRoutines }
        switch lib.main {
        case .today: return Tokens.hueToday
        case .tab: return Tokens.hueTabs
        case .shelf, .method: return Tokens.hueMethods
        case .video: return Tokens.hueVideos
        case .routine: return Tokens.hueRoutines
        case .stats, .fretboard: return Tokens.hueStats
        case .theory: return Tokens.hueVideos
        case .metronome, .tuner, .markdown, .audio: return Tokens.hueTools
        case .browse(let sec): return sec.hue
        }
    }

    private var clockCaption: String {
        guard let v = s.view else { return "" }
        if s.idlePaused { return "idle" }
        if !s.isRunning { return "paused" }
        return v.guided ? "left" : "active"
    }

    private func toolButton(_ t: Tool, @ViewBuilder label: () -> some View) -> some View {
        Button { tool = tool == t ? nil : t } label: { label() }
    }

    /// The metronome, tuner and recorder open as a card inside the window, under the toolbar at the
    /// right. (A system popover anchored to a button in the window's corner could be cut off.)
    @ViewBuilder private var toolCard: some View {
        if let t = tool, t != .focusApps {
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { tool = nil }
                    .accessibilityHidden(true)
                Group {
                    switch t {
                    case .metronome: MetronomePanel()
                    case .tuner: TunerPanel()
                    case .recorder: RecorderPanel()
                    case .focusApps: EmptyView()
                    }
                }
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Tokens.surfaceFloating.color))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Tokens.borderHairline.color))
                .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
                .padding(.top, 8)
                .padding(.trailing, 14)
                .onExitCommand { tool = nil }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
            }
        }
    }

    // MARK: Text (zero "Free practice" strings)

    private var title: String {
        if let v = s.view, v.guided, s.isActive { return "\(v.title) · \(v.index + 1) of \(v.count)" }
        if s.isActive { return s.currentResource ?? "Practice session" }
        if home { return "Home" }
        return s.currentResource ?? lib.resourceName ?? lib.section.title
    }

    private var clockLabel: String {
        guard let v = s.view else { return "No active timer" }
        if s.idlePaused { return "\(v.clockText) active, paused while idle" }
        return v.guided ? "\(v.clockText) left in this block" : "\(v.clockText) practiced"
    }

    private var hasPendingForResource: Bool {
        guard let r = s.currentResource else { return false }
        _ = s.journalVersion
        return ((try? s.journal.reminders()) ?? []).contains { !$0.done && $0.resource?.lowercased() == r.lowercased() }
    }

    private func toggleFocus() {
        if s.focus {
            s.exitFocus()
        } else if !UserDefaults.standard.bool(forKey: FocusMode.askedKey) {
            tool = .focusApps
        } else {
            s.enterFocus(closing: [])
        }
    }
}

/// Full-width 2 pt active block progress bar pinned at the top edge of the detail pane.
struct BlockProgressLine: View {
    @Environment(SessionStore.self) private var s
    var body: some View {
        if let v = s.view, v.guided, s.isActive {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Tokens.borderHairline.color)
                    Rectangle().fill(Tokens.hueRoutines.color).frame(width: geo.size.width * v.progress)
                }
            }
            .frame(height: 2.5)
            .accessibilityHidden(true)
        }
    }
}

// MARK: Break notice

struct BreakBanner: View {
    @Environment(SessionStore.self) private var s
    var body: some View {
        HStack(spacing: 12) {
            HubIcon("cup.and.saucer", size: 16, filled: true)
                .foregroundStyle(Tokens.hueTabs.color)
            Text("50 min of active practice. Take 5 to rest your fretting hand.")
                .font(.hub(TypeScale.small, .medium))
            Spacer()
            Button("Take a break") { s.takeBreak() }.buttonStyle(.link)
            Button("Later") { s.postponeBreak() }.buttonStyle(.link)
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(Tokens.washTabs.color)
        .accessibilityElement(children: .contain)
    }
}

// MARK: Quick routine

struct RoutineSheet: View {
    @Environment(SessionStore.self) private var s
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row] = [Row(title: "Warm-up", minutes: 10), Row(title: "Technique", minutes: 20), Row(title: "Repertoire", minutes: 30)]

    struct Row: Identifiable { let id = UUID(); var title: String; var minutes: Int }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HubBadgeIcon("list.number", hue: Tokens.hueRoutines, size: 30)
                Text("Quick routine").font(.hub(TypeScale.heading, .semibold))
            }
            ForEach($rows) { $r in
                HStack {
                    TextField("Block", text: $r.title).textFieldStyle(.roundedBorder)
                    Stepper("\(r.minutes) min", value: $r.minutes, in: 1...120).frame(width: 130)
                    Button { rows.removeAll { $0.id == r.id } } label: { HubIcon("minus", size: 14) }
                        .buttonStyle(.borderless).accessibilityLabel("Remove block")
                }
            }
            Button("Add block", systemImage: "plus") { rows.append(Row(title: "Block \(rows.count + 1)", minutes: 10)) }.buttonStyle(.link)
            Text("Total: \(rows.reduce(0) { $0 + $1.minutes }) min").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Start") {
                    s.startGuided(rows.filter { !$0.title.isEmpty }.map { BlockSpec(title: $0.title, minutes: Double($0.minutes), resource: nil) })
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(rows.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
