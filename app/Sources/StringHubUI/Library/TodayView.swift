import AppKit
import StringHubDesign
import StringHubKit
import SwiftUI

/// Home (DESIGN v3 §4.3): a full-width, dense, harmonious studio grid showing today's progress metrics,
/// the active routine with all its numbered blocks inline, quick continuation and 2×2 chromatic tools,
/// the Polyrhythm studio, interactive reminders, recent activity and the 6 library shelves — with zero
/// mention of "Free practice".
struct HomeView: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(SessionStore.self) private var s
    @Environment(HubStore.self) private var store

    @State private var totals: PracticeTotals?
    @State private var reminders: [ReminderItem] = []
    @State private var plan: RoutinePlan?
    @State private var todayLines: [LoggedLine] = []
    @State private var reminderDraft = ""

    struct LoggedLine: Identifiable {
        let id = UUID()
        let time: String
        let detail: String
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if dialUp { DialUpBanner() }
                masthead
                if libraryIsEmpty { welcomeCard }
                metricsStrip
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        routineCard.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        continueCard.frame(width: 360).frame(maxHeight: .infinity)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 16) {
                        routineCard
                        continueCard
                    }
                }
                sectionTitle("Toolbox")
                toolsGrid
                remindersCard
                if dialUp { DialUpFooter() }
            }
            .frame(maxWidth: 1180, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .background { if dialUp { DialUpTile() } else { Tokens.surfaceCanvas.color } }
        .task(id: "\(s.journalVersion)-\(lib.version)-\(s.dataFolder.path)-\(lib.todayRoutine ?? "")") { load() }
    }

    /// The Dial-up 2003 finish dresses Home as a 2003 homepage.
    private var dialUp: Bool { StudioTheme.dialUpActive }

    private var libraryIsEmpty: Bool {
        lib.list(.tab).isEmpty && lib.list(.method).isEmpty && lib.list(.video).isEmpty
    }

    /// First run: how to bring your own tabs and books in.
    private var welcomeCard: some View {
        HStack(alignment: .top, spacing: 16) {
            HubBadgeIcon("tray.and.arrow.down", hue: Tokens.hueTabs, size: 44)
            VStack(alignment: .leading, spacing: 8) {
                Text("Bring in your tabs and books")
                    .font(.hub(TypeScale.heading, .semibold))
                Text("Add Guitar Pro tabs (.gp, .gpx, .gp5), LilyPond exercises (.ly), PDF or EPUB methods and audio tracks (mp3, m4a, wav). They are copied into your \(lib.root.lastPathComponent) folder, so the originals stay untouched. You can also drag files or whole folders onto this window.")
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Videos are YouTube links: add one from Videos. A Calibre library can be linked in Settings › Library.")
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    PrimaryButton(title: "Add files", shortcut: nil) { lib.presentAddPanel() }
                    Button("Show folder in Finder") { lib.revealDataFolder() }
                        .buttonStyle(.bordered)
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(Tokens.washTabs.color, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func load() {
        totals = try? s.journal.totals(today: s.today)
        reminders = ((try? s.journal.reminders()) ?? []).filter { !$0.done }
        plan = lib.todayRoutine.flatMap { try? lib.store?.routine(path: $0) }
        todayLines = Self.parseJournalLines((try? s.journal.day(date: s.today)) ?? "")
    }

    static func parseJournalLines(_ raw: String) -> [LoggedLine] {
        raw.split(separator: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("- ") else { return nil }
            let body = String(t.dropFirst(2))
            let parts = body.components(separatedBy: " · ")
            if parts.count >= 2, parts[0].count <= 6, parts[0].contains(":") {
                return LoggedLine(time: parts[0], detail: parts.dropFirst().joined(separator: " · "))
            }
            return LoggedLine(time: "Today", detail: body)
        }
        .reversed()
    }

    // MARK: - Top Masthead

    private var masthead: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(longDate(date: s.today))
                    .font(.hub(24, .semibold))
                Text("Guitar studio · \(lib.root.lastPathComponent) folder")
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
            }
            Spacer(minLength: 12)

            if let v = s.view, s.isActive {
                HStack(spacing: 8) {
                    Circle().fill(Tokens.statusOK.color).frame(width: 8, height: 8)
                    Text("\(v.clockText) \(v.guided ? "left" : "active")")
                        .font(.hub(TypeScale.small, .semibold))
                    Button(s.isRunning ? "Pause" : "Resume") { s.togglePause() }
                        .buttonStyle(.link)
                        .font(.hub(TypeScale.small, .semibold))
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Tokens.washRoutines.color, in: .rect(cornerRadius: Radius.sm))
                .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Tokens.hueRoutines.color.opacity(0.28), lineWidth: 1))
            } else {
                Button { s.togglePause() } label: {
                    HStack(spacing: 7) {
                        HubIcon("play.fill", size: 12, filled: true)
                        Text("Start practice")
                            .font(.hub(TypeScale.small, .semibold))
                    }
                    .foregroundStyle(Tokens.hueRoutines.color)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Tokens.washRoutines.color, in: .rect(cornerRadius: Radius.sm))
                    .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Tokens.hueRoutines.color.opacity(0.30), lineWidth: 1))
                    .contentShape(.rect(cornerRadius: Radius.sm))
                }
                .buttonStyle(MonolithPress())
                .help("Start the practice timer without a routine")
            }
        }
    }

    // MARK: - 4-Card Chromatic Summary Strip

    private var metricsStrip: some View {
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            metricCard(
                title: "Practiced today",
                value: totals.map { minutes($0.today) } ?? "0 min",
                detail: todayLines.isEmpty ? "Play anything to log time" : "\(todayLines.count) logged \(todayLines.count == 1 ? "entry" : "entries")",
                symbol: "calendar",
                hue: Tokens.hueToday
            ) { lib.section = .stats; lib.show(.stats) }

            metricCard(
                title: "This week",
                value: totals.map { minutes($0.week) } ?? "0 min",
                detail: "Rolling 7-day volume",
                symbol: "chart.bar",
                hue: Tokens.hueMethods
            ) { lib.section = .stats; lib.show(.stats) }

            metricCard(
                title: "Active streak",
                value: streakValue(totals?.streak ?? 0),
                detail: (totals?.streak ?? 0) > 0 ? "Keep the chain alive" : "Start a session today",
                symbol: "sparkles",
                hue: Tokens.hueRoutines
            ) { lib.section = .stats; lib.show(.stats) }

        }
    }

    private func streakValue(_ n: UInt32) -> String {
        n == 0 ? "0 days" : (n == 1 ? "1 day" : "\(n) days")
    }

    private func metricCard(title: String, value: String, detail: String, symbol: String, hue: Token, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                HubBadgeIcon(symbol, hue: hue, size: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text(value)
                        .font(.display(20, .semibold))
                        .foregroundStyle(Tokens.inkPrimary.color)
                        .lineLimit(1)
                    Text(title)
                        .font(.hub(TypeScale.small, .medium))
                        .foregroundStyle(hue.color)
                        .lineLimit(1)
                    Text(detail)
                        .font(.ui(12))
                        .foregroundStyle(Tokens.inkMuted.color)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .hubCard(radius: Radius.lg, tint: hue)
            .contentShape(.rect(cornerRadius: Radius.lg))
        }
        .buttonStyle(HomeTileStyle())
        .accessibilityLabel("\(title): \(value), \(detail)")
    }

    // MARK: - Left Column (Today's Routine inline + Polyrhythm Studio)

    @ViewBuilder private var routineCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let path = lib.todayRoutine, let plan {
                let routines = lib.list(.routine)
                let runningThis = lib.runningPath == path && s.isActive
                HStack(spacing: 12) {
                    HubBadgeIcon("list.number", hue: Tokens.hueRoutines, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            if routines.count > 1 {
                                Menu {
                                    ForEach(routines, id: \.path) { r in
                                        Button(r.title) { lib.chooseTodayRoutine(r.path) }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(plan.title).font(.hub(TypeScale.heading, .semibold))
                                        HubIcon("chevron.down", size: 12).foregroundStyle(Tokens.inkMuted.color)
                                    }
                                    .contentShape(Rectangle())
                                }
                                // `.button` + `.plain` lets SwiftUI draw the label. `.borderlessButton`
                                // hands it to AppKit, which on macOS 26 drew a giant chevron and a
                                // glass capsule far larger than the control.
                                .menuStyle(.button)
                                .buttonStyle(.plain)
                                .menuIndicator(.hidden)
                                .fixedSize()
                                .help("Switch today’s routine")
                            } else {
                                Text(plan.title).font(.hub(TypeScale.heading, .semibold))
                            }
                        }
                        Text("\(plan.blocks.count) blocks · \(duration(plan.blocks.reduce(0) { $0 + $1.minutes })) total")
                            .font(.hub(TypeScale.small))
                            .foregroundStyle(Tokens.inkMuted.color)
                    }
                    Spacer(minLength: 8)
                    Button("Details") { lib.show(.routine(path)) }
                        .buttonStyle(.link)
                        .font(.hub(TypeScale.small, .medium))

                    if runningThis {
                        Button("End") { s.endSession() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else {
                        PrimaryButton(title: "Start routine", shortcut: "⌘↩") { lib.startRoutine(path) }
                            .keyboardShortcut(.return, modifiers: .command)
                            .help("Start routine  ⌘↩")
                    }
                }
                .padding(16)
                let at = runningThis ? Int(s.view?.index ?? 0) : 0
                if plan.blocks.indices.contains(at) {
                    let next = plan.blocks[at]
                    Hairline()
                    HStack(spacing: 8) {
                        Text(runningThis ? "Now" : "First")
                            .font(.ui(12, .semibold))
                            .foregroundStyle(Tokens.hueRoutines.color)
                        Text(next.title).font(.hub(TypeScale.small, .medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(duration(next.minutes)).font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        HubBadgeIcon("list.number", hue: Tokens.hueRoutines, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Today’s routine").font(.hub(TypeScale.heading, .semibold))
                            Text("Create a structured Markdown routine to step through tabs, books and segments automatically.")
                                .font(.hub(TypeScale.small))
                                .foregroundStyle(Tokens.inkMuted.color)
                        }
                    }
                    PrimaryButton(title: "Create example routine") { lib.createExampleRoutine() }
                        .padding(.top, 4)
                }
                .padding(18)
            }
        }
        .hubCard(tint: Tokens.hueRoutines)
    }


    private func sectionTitle(_ t: String) -> some View {
        Text(t)
            .font(.hub(TypeScale.heading, .semibold))
            .padding(.top, 4)
    }

    /// The last thing opened, one click away. Empty state points at the library.
    private var continueCard: some View {
        Group {
            if let last = lib.recentExisting.first {
                let hue = pathHue(last)
                Button { openPath(last) } label: {
                    HStack(spacing: 12) {
                        HubBadgeIcon(symbol(last), hue: hue, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Continue where you left off")
                                .font(.ui(12, .semibold))
                                .foregroundStyle(hue.color)
                            Text(lib.titleOf(last))
                                .font(.hub(TypeScale.body, .semibold))
                                .foregroundStyle(Tokens.inkPrimary.color)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 6)
                        HubIcon("arrow.right", size: 15).foregroundStyle(hue.color)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .hubCard(tint: hue)
                    .contentShape(.rect(cornerRadius: Radius.md))
                }
                .buttonStyle(HomeTileStyle())
            } else {
                HStack(spacing: 12) {
                    HubBadgeIcon("clock.arrow.circlepath", hue: Tokens.hueToday, size: 36)
                    Text("What you open last shows up here.")
                        .font(.hub(TypeScale.small))
                        .foregroundStyle(Tokens.inkMuted.color)
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .hubCard(tint: Tokens.hueToday)
            }
        }
    }

    /// The tools, as cards: one click each.
    private var toolsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
            toolTile(title: "Polymeter", detail: "\(s.metronome.bpm) bpm · layered pulses", symbol: "metronome", hue: Tokens.hueTools) {
                lib.show(.metronome)
            }
            toolTile(title: "Tuner", detail: "A4 = \(Int(s.tuner.a4)) Hz", symbol: "tuningfork", hue: Tokens.hueMethods) {
                lib.show(.tuner)
            }
            toolTile(title: "Fretboard trainer", detail: "Find the notes", symbol: "grid", hue: Tokens.hueStats) {
                lib.show(.fretboard)
            }
            toolTile(title: "Chords & scales", detail: "Shapes, modes, piano", symbol: "music.note.list", hue: Tokens.hueVideos) {
                lib.show(.theory)
            }
            toolTile(title: "Recorder", detail: count(s.takes.count, "take"), symbol: "record.circle", hue: Tokens.statusDanger) {
                s.requestedTool = "recorder"
            }
        }
    }

    private func toolTile(title: String, detail: String, symbol: String, hue: Token, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HubBadgeIcon(symbol, hue: hue, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.hub(TypeScale.body, .semibold)).lineLimit(1)
                    Text(detail).font(.ui(12, .medium)).foregroundStyle(Tokens.inkMuted.color).lineLimit(1)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hubCard(tint: hue)
            .contentShape(.rect(cornerRadius: Radius.md))
        }
        .buttonStyle(HomeTileStyle())
        .accessibilityLabel("\(title), \(detail)")
    }

    private var remindersCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Pending reminders + quick add
            HStack(spacing: 8) {
                HubBadgeIcon("bell", hue: Tokens.hueToday, size: 26)
                Text("Reminders").font(.hub(TypeScale.body, .semibold))
                if !reminders.isEmpty {
                    Text("\(reminders.count)")
                        .font(.ui(12, .semibold))
                        .foregroundStyle(Tokens.hueToday.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(Tokens.washToday.color, in: Capsule())
                }
                Spacer()
            }

            HStack(spacing: 6) {
                TextField("Add a reminder for next session…", text: $reminderDraft)
                    .textFieldStyle(.plain)
                    .font(.hub(TypeScale.small))
                    .onSubmit(addQuickReminder)
                if !reminderDraft.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button(action: addQuickReminder) {
                        HubIcon("plus", size: 13).foregroundStyle(Tokens.hueToday.color)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Tokens.surfaceCanvas.color, in: .rect(cornerRadius: Radius.xs))
            .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(Tokens.borderStrong.color, lineWidth: 1))

            if reminders.isEmpty {
                Text("All clear. Jot down cues here or in any block note.")
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(reminders.prefix(4), id: \.line) { r in
                        Button { s.write { try $0.setDone(line: r.line, done: !r.done) } } label: {
                            HStack(alignment: .top, spacing: 8) {
                                HubCheckbox(done: r.done).padding(.top, 2)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(r.text).font(.hub(TypeScale.small, .medium)).lineLimit(2)
                                    if let res = r.resource {
                                        Text(res).font(.ui(12)).foregroundStyle(Tokens.hueToday.color)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(r.text)
                        .accessibilityHint("Mark as done")
                    }
                }
            }

        }
        .padding(16)
        .hubCard(tint: Tokens.hueToday)
    }

    private func addQuickReminder() {
        let t = reminderDraft.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        s.write { _ = try $0.addReminder(text: t, resource: nil, date: s.today) }
        reminderDraft = ""
    }

    private func count(_ n: Int, _ noun: String) -> String { n == 1 ? "1 \(noun)" : "\(n) \(noun)s" }

    private func isTab(_ p: String) -> Bool {
        ["gp", "gpx", "gp5", "gp4", "gp3", "ly"].contains(URL(fileURLWithPath: p).pathExtension.lowercased())
    }

    private func symbol(_ p: String) -> String {
        if isTab(p) { return "guitars" }
        if p.hasPrefix("/") || p.hasPrefix("Methods/") { return "book.closed" }
        if p.hasPrefix("Videos/") { return "play.rectangle" }
        if p.hasPrefix("Routines/") { return "list.number" }
        return "guitars"
    }

    private func pathHue(_ p: String) -> Token {
        if isTab(p) { return Tokens.hueTabs }
        if p.hasPrefix("/") || p.hasPrefix("Methods/") { return Tokens.hueMethods }
        if p.hasPrefix("Videos/") { return Tokens.hueVideos }
        if p.hasPrefix("Routines/") { return Tokens.hueRoutines }
        return Tokens.hueToday
    }

    private func openPath(_ p: String) {
        if isTab(p) { lib.show(.tab(p)) }
        else if p.hasPrefix("/") || p.hasPrefix("Methods/") { lib.show(.method(p, page: lib.pages[p] ?? 1)) }
        else if p.hasPrefix("Videos/") { lib.show(.video(p, segment: nil)) }
        else if p.hasPrefix("Routines/") { lib.show(.routine(p)) }
        else { lib.show(.tab(p)) }
    }
}

/// Home tiles: subtle wash on hover and press.
struct HomeTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverFill(pressed: configuration.isPressed) { configuration.label }
    }

    private struct HoverFill<Label: View>: View {
        let pressed: Bool
        @ViewBuilder let label: () -> Label
        @State private var hover = false
        var body: some View {
            label()
                .brightness(pressed ? -0.03 : (hover ? 0.015 : 0))
                .onHover { hover = $0 }
        }
    }
}

/// Block lengths: "45 s" under a minute, else as `minutes`.
func duration(_ m: Double) -> String {
    m < 1 ? "\(Int((m * 60).rounded())) s" : minutes(UInt32(m.rounded()))
}

func minutes(_ m: UInt32) -> String {
    m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
}

// MARK: - Routine detail page (Library › Routines › one routine)

struct RoutineSheetView: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(SessionStore.self) private var s
    let path: String
    var routines: [LibraryItem] = []
    @State private var plan: RoutinePlan?
    @State private var lastBPM: [String: UInt32] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let plan {
                HStack(alignment: .center, spacing: 14) {
                    HubBadgeIcon("list.number", hue: Tokens.hueRoutines, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        if routines.count > 1 {
                            Menu {
                                ForEach(routines, id: \.path) { r in
                                    Button(r.title) { lib.chooseTodayRoutine(r.path) }
                                }
                            } label: {
                                Text(plan.title).font(.hub(24, .semibold))
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .fixedSize()
                            .help("Choose today’s routine")
                        } else {
                            Text(plan.title).font(.hub(24, .semibold))
                        }
                        Text("\(plan.blocks.count) blocks · \(duration(plan.blocks.reduce(0) { $0 + $1.minutes }))")
                            .font(.hub(TypeScale.small))
                            .foregroundStyle(Tokens.inkMuted.color)
                    }
                    Spacer()
                    IconButton(symbol: "square.and.pencil", label: "Edit the routine Markdown file") {
                        NSWorkspace.shared.open(lib.url(path))
                    }
                    if lib.runningPath == path && s.isActive {
                        Button("End session") { s.endSession() }
                            .buttonStyle(.bordered)
                    } else {
                        PrimaryButton(title: "Start routine", shortcut: "⌘↩") { lib.startRoutine(path) }
                            .keyboardShortcut(.return, modifiers: .command)
                            .help("Start routine  ⌘↩")
                    }
                }

                VStack(spacing: 0) {
                    ForEach(Array(plan.blocks.enumerated()), id: \.offset) { i, b in
                        blockRow(i, b, current: isCurrent(i), done: isDone(i))
                        if i < plan.blocks.count - 1 {
                            Hairline().padding(.leading, 56)
                        }
                    }
                }
                .hubCard(tint: Tokens.hueRoutines)

                if !plan.problems.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("These lines could not be read as blocks:", systemImage: "exclamationmark.triangle")
                            .font(.hub(TypeScale.small, .medium))
                            .foregroundStyle(Tokens.statusWarn.color)
                        ForEach(plan.problems, id: \.self) { Text($0).font(.hub(TypeScale.small)) }
                    }
                    .padding(14)
                    .hubCard(tint: Tokens.statusWarn)
                }
            } else {
                Text("Reading the routine…").foregroundStyle(Tokens.inkMuted.color).padding(.vertical, 24)
            }
        }
        .task(id: "\(path)-\(lib.version)") { load() }
    }

    private func isCurrent(_ i: Int) -> Bool {
        lib.runningPath == path && s.isActive && Int(s.view?.index ?? 0) == i
    }

    private func isDone(_ i: Int) -> Bool {
        lib.runningPath == path && s.isActive && i < Int(s.view?.index ?? 0)
    }

    private func load() {
        plan = try? lib.store?.routine(path: path)
        var bpm: [String: UInt32] = [:]
        for b in plan?.blocks ?? [] {
            if let h = try? s.journal.history(resource: b.title, limit: 1).first, let m = h.maxBpm { bpm[b.title] = m }
        }
        lastBPM = bpm
    }

    private func blockRow(_ i: Int, _ b: RoutineStep, current: Bool, done: Bool) -> some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(current ? Tokens.hueRoutines.color : (done ? Tokens.statusOK.wash().color : Tokens.washRoutines.color))
                if current {
                    HubIcon("play.fill", size: 12, filled: true).foregroundStyle(Tokens.ctaInk.color)
                } else if done {
                    HubIcon("checkmark", size: 12).foregroundStyle(Tokens.statusOK.color)
                } else {
                    Text("\(i + 1)")
                        .font(.hub(TypeScale.body, .semibold))
                        .foregroundStyle(Tokens.hueRoutines.color)
                }
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(b.title)
                    .font(.hub(TypeScale.body, current ? .semibold : .medium))
                    .foregroundStyle(done ? Tokens.inkMuted.color : Tokens.inkPrimary.color)
                Text(details(b))
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            if let last = lastBPM[b.title] {
                Text("last \(last) bpm")
                    .font(.hub(TypeScale.small, .medium))
                    .foregroundStyle(Tokens.hueTabs.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Tokens.washTabs.color, in: Capsule())
            }
            Text(duration(b.minutes))
                .font(.hub(TypeScale.body, .semibold))
                .foregroundStyle(current ? Tokens.hueRoutines.color : Tokens.inkPrimary.color)
                .frame(minWidth: 68, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(current ? Tokens.washRoutines.color : .clear)
        .overlay(alignment: .leading) {
            if current { Rectangle().fill(Tokens.hueRoutines.color).frame(width: 3.5) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private func details(_ b: RoutineStep) -> String {
        var parts: [String] = []
        if let r = b.resource {
            var name = lib.titleOf(r)
            if let p = LibraryModel.page(b.anchor) { name += " · p. \(p)" } else if let a = b.anchor { name += " · \(a)" }
            if let c = b.companion { name += " + \(lib.titleOf(c))" }
            parts.append(name)
        }
        if let f = b.barFrom { parts.append(b.barTo.map { $0 != f ? "bars \(f)–\($0)" : "bar \(f)" } ?? "bar \(f)") }
        if let bpm = b.bpm { parts.append("\(bpm) bpm") }
        if let n = b.note { parts.append(n) }
        return parts.isEmpty ? "Timer & metronome block" : parts.joined(separator: " · ")
    }
}

struct RoutinePage: View {
    let path: String
    var body: some View {
        ScrollView {
            RoutineSheetView(path: path)
                .frame(maxWidth: 960, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
        }
        .background(Tokens.surfaceCanvas.color)
    }
}
