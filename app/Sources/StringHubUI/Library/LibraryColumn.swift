import AppKit
import StringHubDesign
import StringHubKit
import SwiftUI

// MARK: - Chromatic mapping for sections and items (DESIGN v3 §2.2)

extension LibrarySection {
    var hue: Token {
        switch self {
        case .today: Tokens.hueToday
        case .routines: Tokens.hueRoutines
        case .tabs: Tokens.hueTabs
        case .methods: Tokens.hueMethods
        case .videos: Tokens.hueVideos
        case .audio: Tokens.hueTools
        case .stats: Tokens.hueStats
        }
    }

    var wash: Token {
        switch self {
        case .today: Tokens.washToday
        case .routines: Tokens.washRoutines
        case .tabs: Tokens.washTabs
        case .methods: Tokens.washMethods
        case .videos: Tokens.washVideos
        case .audio: Tokens.washTools
        case .stats: Tokens.washStats
        }
    }
}

extension ItemKind {
    var hue: Token {
        switch self {
        case .tab: Tokens.hueTabs
        case .method, .chapter, .exercise: Tokens.hueMethods
        case .video, .segment, .playlist: Tokens.hueVideos
        case .routine: Tokens.hueRoutines
        case .journal: Tokens.hueToday
        case .note, .audio: Tokens.hueTools
        }
    }
}

/// Left sidebar: built on `List` with `.listStyle(.sidebar)` inside `NavigationSplitView` so macOS 26
/// renders it as a floating rounded Liquid Glass panel with the window traffic lights inside
/// (matching `docs/reference/sidebar-example-clips.png`).
struct LibraryColumn: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(SessionStore.self) private var s
    @Environment(HubStore.self) private var store

    @AppStorage("sidebarLibraryExpanded") private var libraryExpanded = true
    @AppStorage("sidebarToolsExpanded") private var toolsExpanded = true
    @AppStorage("sidebarRoutinesExpanded") private var routinesExpanded = true

    @State private var todayMinutes: UInt32 = 0

    private var hasInspectableResource: Bool {
        switch lib.main {
        case .tab, .method: return true
        default:
            switch lib.split {
            case .tab, .method: return true
            default: return false
            }
        }
    }

    var body: some View {
        @Bindable var lib = lib
        List {
            // Top mode switch appears cleanly when a tab/method is open (or when `leftResource` is active).
            if hasInspectableResource || lib.leftResource {
                HubSegmented(selection: $lib.leftResource, options: [(false, "Library"), (true, "Inspector")], height: 28)
                    .listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 6, trailing: 6))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            if lib.leftResource {
                ResourceSidebarRows()
            } else {
                // Hero item: Today (highlighted with translucent cobalt and right counter, divider below)
                SidebarNavRow(
                    title: "Home",
                    symbol: "calendar",
                    hue: Tokens.hueToday,
                    badge: todayBadge,
                    isSelected: lib.main == .today,
                    isHero: true
                ) {
                    lib.split = nil
                    lib.show(.today)
                }
                .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

                Hairline()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)

                // Group 1: LIBRARY
                SidebarGroupHeader(
                    title: "LIBRARY",
                    expanded: $libraryExpanded,
                    addHelp: "Add tabs, methods or folders to your library",
                    onAdd: { lib.presentAddPanel() }
                )
                .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 2, trailing: 8))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

                if libraryExpanded {
                    ForEach([LibrarySection.routines, .tabs, .methods, .videos, .audio, .stats]) { sec in
                        SidebarNavRow(
                            title: sec.title,
                            symbol: sec.symbol,
                            hue: sec.hue,
                            badge: countBadge(for: sec),
                            isSelected: isSectionSelected(sec)
                        ) {
                            select(sec)
                        }
                        .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }

                    SidebarNavRow(
                        title: "Technique map",
                        symbol: "tree-structure",
                        hue: Tokens.hueTools,
                        badge: nil,
                        isSelected: lib.main == .markdown("Techniques.md")
                    ) {
                        lib.split = nil
                        lib.openTechniqueMap()
                    }
                    .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }

                // Group 2: TOOLS
                SidebarGroupHeader(title: "TOOLS", expanded: $toolsExpanded)
                    .listRowInsets(EdgeInsets(top: 12, leading: 8, bottom: 2, trailing: 8))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)

                if toolsExpanded {
                    SidebarNavRow(
                        title: "Polymeter",
                        symbol: "metronome",
                        hue: Tokens.hueTools,
                        badge: "\(s.metronome.bpm)",
                        isSelected: lib.main == .metronome
                    ) {
                        lib.split = nil
                        lib.show(.metronome)
                    }
                    .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)

                    SidebarNavRow(
                        title: "Fretboard trainer",
                        symbol: "grid",
                        hue: Tokens.hueStats,
                        badge: nil,
                        isSelected: lib.main == .fretboard
                    ) {
                        lib.split = nil
                        lib.show(.fretboard)
                    }
                    .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)

                    SidebarNavRow(
                        title: "Chords & scales",
                        symbol: "music.note.list",
                        hue: Tokens.hueVideos,
                        badge: nil,
                        isSelected: lib.main == .theory
                    ) {
                        lib.split = nil
                        lib.show(.theory)
                    }
                    .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)

                    SidebarNavRow(
                        title: "Tuner",
                        symbol: "tuningfork",
                        hue: Tokens.hueMethods,
                        badge: "\(Int(s.tuner.a4)) Hz",
                        isSelected: lib.main == .tuner
                    ) {
                        lib.split = nil
                        lib.show(.tuner)
                    }
                    .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }

                // Group 3: ROUTINES (replaces the removed Techniques dump; collapsible + quick create)
                let routines = lib.list(.routine)
                SidebarGroupHeader(
                    title: "ROUTINES",
                    expanded: $routinesExpanded,
                    addHelp: "New quick routine",
                    onAdd: { s.showRoutine = true }
                )
                .listRowInsets(EdgeInsets(top: 12, leading: 8, bottom: 2, trailing: 8))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

                if routinesExpanded {
                    if routines.isEmpty {
                        Button { lib.createExampleRoutine() } label: {
                            HStack(spacing: 8) {
                                HubIcon("plus", size: 13).foregroundStyle(Tokens.hueRoutines.color)
                                Text("Create example routine")
                                    .font(.hub(TypeScale.small, .medium))
                                    .foregroundStyle(Tokens.inkMuted.color)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(routines.prefix(5), id: \.path) { r in
                            let open = lib.main == .routine(r.path)
                            SidebarNavRow(
                                title: r.title,
                                symbol: lib.runningPath == r.path && s.isActive ? "play.circle" : "list.number",
                                hue: Tokens.hueRoutines,
                                badge: lib.runningPath == r.path && s.isActive ? "Live" : nil,
                                isSelected: open
                            ) {
                                lib.split = nil
                                lib.show(.routine(r.path))
                            }
                            .contextMenu { TagMenu(item: r) }
                            .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                RoutineMini()
                SidebarBottomBar()
            }
        }
        .sheet(item: $lib.tagEditing) { TagSheet(item: $0) }
        .task(id: "\(s.journalVersion)-\(lib.version)-\(s.dataFolder.path)") {
            todayMinutes = (try? s.journal.totals(today: s.today))?.today ?? 0
        }
    }

    private var todayBadge: String? {
        if todayMinutes > 0 { return "\(todayMinutes)m" }
        if let p = lib.todayRoutine, let plan = try? lib.store?.routine(path: p), !plan.blocks.isEmpty {
            return "\(plan.blocks.count)"
        }
        return nil
    }

    private func countBadge(for sec: LibrarySection) -> String? {
        let n: Int
        switch sec {
        case .today, .stats: return nil
        case .routines: n = lib.list(.routine).count
        case .tabs: n = lib.list(.tab).count
        case .methods: n = lib.list(.method).count
        case .videos: n = lib.list(.video).count
        case .audio: n = lib.list(.audio).count
        }
        return n > 0 ? "\(n)" : nil
    }

    private func isSectionSelected(_ sec: LibrarySection) -> Bool {
        switch lib.main {
        case .today: return sec == .today
        case .shelf, .method: return sec == .methods
        case .stats: return sec == .stats
        case .tab: return sec == .tabs
        case .video: return sec == .videos
        case .audio: return sec == .audio
        case .routine: return sec == .routines
        case .browse(let active): return active == sec
        default: return false
        }
    }

    private func select(_ sec: LibrarySection) {
        lib.split = nil
        lib.section = sec
        switch sec {
        case .today: lib.show(.today)
        case .methods: lib.show(.shelf)
        case .stats: lib.show(.stats)
        default: lib.show(.browse(sec))
        }
    }
}

// MARK: - Sidebar building blocks

/// Collapsible section header in tracked small-caps with `+` and `⌄` controls (matching reference).
private struct SidebarGroupHeader: View {
    let title: String
    @Binding var expanded: Bool
    var addHelp: String? = nil
    var onAdd: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .hub) { expanded.toggle() }
            } label: {
                Text(title)
                    .font(.ui(11.5, .semibold))
                    .tracking(0.9)
                    .foregroundStyle(Tokens.inkMuted.color)
                Spacer(minLength: 4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), \(expanded ? "expanded" : "collapsed")")

            if let onAdd {
                Button(action: onAdd) {
                    HubIcon("plus", size: 13)
                        .foregroundStyle(Tokens.inkMuted.color)
                        .frame(width: 22, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(addHelp ?? "Add")
                .accessibilityLabel(addHelp ?? "Add")
            }

            Button {
                withAnimation(reduceMotion ? nil : .hub) { expanded.toggle() }
            } label: {
                HubIcon(expanded ? "chevron.down" : "chevron.right", size: 12)
                    .foregroundStyle(Tokens.inkMuted.color)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        .frame(height: 22)
    }
}

/// Sidebar navigation row: filled colored icon, 15 pt text, optional counter, translucent hue highlight when selected.
private struct SidebarNavRow: View {
    let title: String
    let symbol: String
    let hue: Token
    let badge: String?
    let isSelected: Bool
    var isHero = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                HubIcon(symbol, size: isHero ? 18 : 17, filled: true)
                    .foregroundStyle(hue.color)
                    .frame(width: 20)
                Text(title)
                    .font(.hub(TypeScale.body, isSelected || isHero ? .semibold : .regular))
                    .foregroundStyle(Tokens.inkPrimary.color)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let badge {
                    Text(badge)
                        .font(.hub(TypeScale.small, isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? hue.color : Tokens.inkMuted.color)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: isHero ? 36 : 32)
            .background(rowBackground, in: .rect(cornerRadius: isHero ? 10 : 8))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: isHero ? 10 : 8)
                        .strokeBorder(hue.color.opacity(0.24), lineWidth: 1)
                }
            }
            .contentShape(.rect(cornerRadius: isHero ? 10 : 8))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var rowBackground: Color {
        if isSelected {
            return hue.wash(lightAlpha: 0.16, darkAlpha: 0.24).color
        }
        if hovering {
            return hue.wash(lightAlpha: 0.08, darkAlpha: 0.12).color
        }
        if isHero {
            return hue.wash(lightAlpha: 0.06, darkAlpha: 0.09).color
        }
        return .clear
    }
}

/// Bottom footer of the floating sidebar: circular Settings gear on the bottom-left (like reference),
/// quick search and rescan actions on the right.
private struct SidebarBottomBar: View {
    @Environment(LibraryModel.self) private var lib

    var body: some View {
        HStack(spacing: 8) {
            SettingsLink {
                ZStack {
                    Circle()
                        .fill(Tokens.surfaceSubtle.color)
                        .overlay(Circle().strokeBorder(Tokens.borderHairline.color, lineWidth: 1))
                    HubIcon("gearshape.fill", size: 16, filled: true)
                        .foregroundStyle(Tokens.inkMuted.color)
                }
                .frame(width: 32, height: 32)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Settings  ⌘,")
            .accessibilityLabel("Settings")

            Spacer()

            IconButton(symbol: "magnifyingglass", label: "Search library  ⌘K") {
                lib.showSearch = true
            }
            IconButton(symbol: "arrow.clockwise", label: lib.scanning ? "Scanning…" : "Rescan practice folder  ⇧⌘R") {
                lib.refresh(force: true)
            }
            .disabled(lib.scanning)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// The running guided routine at the foot of the sidebar: preserved per user feedback and enriched
/// with Coral tint, inline progress bar, pause control and upcoming blocks.
struct RoutineMini: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(SessionStore.self) private var s

    var body: some View {
        if let v = s.view, v.guided, s.isActive {
            let blocks = lib.running?.blocks ?? []
            let i = Int(v.index)
            VStack(alignment: .leading, spacing: 8) {
                Hairline()
                HStack {
                    HStack(spacing: 5) {
                        HubIcon("list.number", size: 13, filled: true)
                            .foregroundStyle(Tokens.hueRoutines.color)
                        Text("GUIDED ROUTINE")
                            .font(.ui(11, .semibold))
                            .tracking(0.8)
                            .foregroundStyle(Tokens.hueRoutines.color)
                    }
                    Spacer()
                    Text("\(i + 1) / \(v.count)")
                        .font(.hub(TypeScale.small, .semibold))
                        .foregroundStyle(Tokens.inkMuted.color)
                }
                .padding(.horizontal, 4)
                .padding(.top, 4)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .center, spacing: 8) {
                        Button { s.togglePause() } label: {
                            HubIcon(s.isRunning ? "pause.fill" : "play.fill", size: 13, filled: true)
                                .foregroundStyle(Tokens.hueRoutines.color)
                                .frame(width: 24, height: 24)
                                .background(Tokens.hueRoutines.color.opacity(0.14), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help(s.isRunning ? "Pause block" : "Resume block")

                        VStack(alignment: .leading, spacing: 1) {
                            Text(v.title)
                                .font(.hub(TypeScale.body, .semibold))
                                .lineLimit(1)
                            Text("\(v.clockText) left\(bpm(blocks, i).map { " · \($0) bpm" } ?? "")")
                                .font(.hub(TypeScale.small))
                                .foregroundStyle(Tokens.inkMuted.color)
                        }
                        Spacer(minLength: 0)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Tokens.borderHairline.color)
                            Capsule().fill(Tokens.hueRoutines.color)
                                .frame(width: max(4, geo.size.width * v.progress))
                        }
                    }
                    .frame(height: 3)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Tokens.washRoutines.color, in: .rect(cornerRadius: Radius.md))
                .overlay(alignment: .leading) {
                    UnevenRoundedRectangle(topLeadingRadius: Radius.md, bottomLeadingRadius: Radius.md)
                        .fill(Tokens.hueRoutines.color)
                        .frame(width: 3.5)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Active block \(i + 1) of \(v.count): \(v.title)")

                ForEach(Array(blocks.enumerated()).filter { $0.offset > i }.prefix(2), id: \.offset) { n, b in
                    HStack(spacing: 8) {
                        Text("\(n + 1)")
                            .font(.hub(TypeScale.small, .semibold))
                            .foregroundStyle(Tokens.hueRoutines.color)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(b.title).font(.hub(TypeScale.small, .medium)).lineLimit(1)
                            Text("\(mmss(b.minutes))\(b.bpm.map { " · \($0) bpm" } ?? "")")
                                .font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
    }

    private func bpm(_ blocks: [RoutineStep], _ i: Int) -> Int? {
        if blocks.indices.contains(i), let b = blocks[i].bpm { return Int(b) }
        return s.blockTargetBPM
    }

    private func mmss(_ minutes: Double) -> String {
        let t = Int((minutes * 60).rounded())
        return String(format: "%02d:%02d", t / 60, t % 60)
    }
}

// MARK: - Resource Inspector Rows inside the floating List

private struct ResourceSidebarRows: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(HubStore.self) private var store

    var body: some View {
        if let methodPath = activeMethodPath {
            MethodOutlineRows(path: methodPath)
        } else if hasActiveTab, let info = store.info {
            TracksHeader()
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 2, trailing: 4))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            ForEach(Array(info.tracks.enumerated()), id: \.offset) { i, t in
                TrackRow(index: i, track: t)
                    .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        } else {
            Text("Open a tab to inspect its tracks, or a method book to jump through chapters and marked exercises.")
                .font(.hub(TypeScale.small))
                .foregroundStyle(Tokens.inkMuted.color)
                .padding(8)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }

    private var activeMethodPath: String? {
        if case .method(let p, _) = lib.main { return p }
        if case .method(let p, _) = lib.split { return p }
        return nil
    }

    private var hasActiveTab: Bool {
        if case .tab = lib.main { return true }
        if case .tab = lib.split { return true }
        return store.info != nil
    }
}

private struct MethodOutlineRows: View {
    @Environment(LibraryModel.self) private var lib
    let path: String
    @State private var chapters: [Chapter] = []
    @State private var exercises: [MethodExercise] = []

    private var unit: String { MethodFormat(path) == .epub ? "§" : "p." }

    var body: some View {
        HStack {
            Text("EXERCISES")
                .font(.ui(11.5, .semibold))
                .tracking(0.9)
                .foregroundStyle(Tokens.inkMuted.color)
            Spacer()
            Button { lib.showMarkExercise = true } label: {
                HubIcon("plus", size: 13).foregroundStyle(Tokens.hueMethods.color)
            }
            .buttonStyle(.plain)
            .help("Mark exercise  ⌘B")
        }
        .padding(.horizontal, 8)
        .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 2, trailing: 4))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)

        if exercises.isEmpty {
            Text("None yet. Mark one with ⌘B.")
                .font(.hub(TypeScale.small))
                .foregroundStyle(Tokens.inkMuted.color)
                .padding(.horizontal, 8)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        } else {
            ForEach(Array(exercises.enumerated()), id: \.offset) { _, e in
                Button { lib.show(.method(path, page: Int(e.page))) } label: {
                    HStack(spacing: 8) {
                        HubIcon("bookmark", size: 14, filled: true).foregroundStyle(Tokens.hueMethods.color)
                        Text(e.name).font(.hub(TypeScale.body, .medium)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(unit) \(e.page)\(e.bpm.map { " · \($0)" } ?? "")")
                            .font(.hub(TypeScale.small))
                            .foregroundStyle(Tokens.inkMuted.color)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }

        Text("CONTENTS")
            .font(.ui(11.5, .semibold))
            .tracking(0.9)
            .foregroundStyle(Tokens.inkMuted.color)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 2, trailing: 4))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

        if chapters.isEmpty {
            Text(MethodFormat(path) == .epub ? "This book has no table of contents." : "This PDF has no outline.")
                .font(.hub(TypeScale.small))
                .foregroundStyle(Tokens.inkMuted.color)
                .padding(.horizontal, 8)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        } else {
            ForEach(Array(chapters.enumerated()), id: \.offset) { _, c in
                let active = (lib.pages[path] ?? 1) == Int(c.page)
                Button { lib.show(.method(path, page: Int(c.page))) } label: {
                    HStack(spacing: 8) {
                        Text(c.title)
                            .font(.hub(TypeScale.body, active ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text("\(c.page)")
                            .font(.hub(TypeScale.small))
                            .foregroundStyle(active ? Tokens.hueMethods.color : Tokens.inkMuted.color)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(active ? Tokens.washMethods.color : .clear, in: .rect(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
        Color.clear.frame(height: 1)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .task(id: "\(path)-\(lib.version)") {
                exercises = (try? lib.store?.exercises(method: path)) ?? []
                let u = lib.url(path)
                chapters = await Task.detached(priority: .userInitiated) { LibraryModel.outline(of: u) }.value
            }
    }
}

// MARK: - Full-width Library Section Browser (Tabs, Routines, Videos)

struct BrowsePage: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(SessionStore.self) private var s
    @Environment(HubStore.self) private var store
    let section: LibrarySection

    @State private var filter = ""
    @State private var videoLink = ""
    @State private var addingVideo = false
    /// The folder being browsed, as path components under the section's folder.
    @State private var folder: [String] = []

    private var items: [LibraryItem] {
        let raw: [LibraryItem]
        switch section {
        case .routines, .today: raw = lib.list(.routine)
        case .tabs: raw = lib.list(.tab)
        case .methods: raw = lib.list(.method)
        case .videos: raw = lib.list(.playlist) + lib.list(.video)
        case .audio: raw = lib.list(.audio)
        case .stats: raw = []
        }
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return raw }
        return raw.filter {
            $0.title.lowercased().contains(q)
                || $0.location.lowercased().contains(q)
                || $0.tags.contains { $0.lowercased().contains(q) }
        }
    }

    var body: some View {
        let all = items
        let browsing = filter.trimmingCharacters(in: .whitespaces).isEmpty && [.tabs, .methods, .videos, .audio].contains(section)
        let list = browsing ? all.filter { FolderExplorer.dir(of: $0) == folder } : all
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(count: all.count)

                if section == .videos {
                    addVideoCard
                }

                if browsing {
                    FolderExplorer(section: section, rootName: folderName, items: all, folder: $folder)
                }

                if list.isEmpty && (!browsing || (folder.isEmpty && all.isEmpty)) {
                    emptyCard
                } else if list.isEmpty {
                    EmptyView()
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { idx, it in
                            LibraryRow(item: it)
                            if idx < list.count - 1 {
                                Hairline().padding(.leading, 56)
                            }
                        }
                    }
                    .hubCard(tint: section.hue)
                }
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(Tokens.surfaceCanvas.color)
        .onAppear { lib.section = section }
        .onChange(of: section) { _, _ in folder = [] }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 14) {
            HubBadgeIcon(section.symbol, hue: section.hue, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    Text(section.title).font(.hub(24, .semibold))
                    Text("\(count)")
                        .font(.hub(TypeScale.small, .semibold))
                        .foregroundStyle(section.hue.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(section.wash.color, in: Capsule())
                }
                Text(subtitle)
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
            }
            Spacer(minLength: 16)

            HStack(spacing: 8) {
                HubIcon("magnifyingglass", size: 14).foregroundStyle(Tokens.inkMuted.color)
                TextField("Filter \(section.title.lowercased())…", text: $filter)
                    .textFieldStyle(.plain)
                    .font(.hub(TypeScale.small))
                    .frame(width: 170)
                if !filter.isEmpty {
                    Button { filter = "" } label: { HubIcon("xmark", size: 12).foregroundStyle(Tokens.inkMuted.color) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Tokens.surfaceFloating.color, in: .rect(cornerRadius: Radius.sm))
            .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Tokens.borderStrong.color, lineWidth: 1))

            primaryAction

            IconButton(symbol: "folder", label: "Show \(folderName) in Finder") {
                NSWorkspace.shared.open(lib.root.appendingPathComponent(folderName, isDirectory: true))
            }
            IconButton(symbol: "arrow.clockwise", label: "Rescan folder") {
                lib.refresh(force: true)
            }
        }
    }

    @ViewBuilder private var primaryAction: some View {
        switch section {
        case .tabs:
            PrimaryButton(title: "Open file…") { presentOpenPanel(store) }
        case .routines:
            PrimaryButton(title: "Quick routine") { s.showRoutine = true }
        default:
            EmptyView()
        }
    }

    private var addVideoCard: some View {
        HStack(spacing: 10) {
            HubBadgeIcon("play.rectangle", hue: Tokens.hueVideos, size: 30)
            TextField("Paste a YouTube link to save it in Videos/…", text: $videoLink)
                .textFieldStyle(.plain)
                .font(.hub(TypeScale.body))
                .onSubmit(addVideo)
            Spacer(minLength: 8)
            PrimaryButton(title: addingVideo ? "Adding…" : "Add video") { addVideo() }
                .disabled(addingVideo || videoLink.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .hubCard(tint: Tokens.hueVideos)
    }

    private var emptyCard: some View {
        VStack(spacing: 10) {
            HubBadgeIcon(section.symbol, hue: section.hue, size: 44)
            Text(filter.isEmpty ? "No \(section.title.lowercased()) yet" : "No matches for “\(filter)”")
                .font(.hub(TypeScale.heading, .semibold))
            Text(emptyHint)
                .font(.hub(TypeScale.body))
                .foregroundStyle(Tokens.inkMuted.color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            if filter.isEmpty && section == .routines {
                PrimaryButton(title: "Create example routine") { lib.createExampleRoutine() }
                    .padding(.top, 4)
            }
        }
        .padding(36)
        .frame(maxWidth: .infinity)
        .hubCard()
    }

    private var subtitle: String {
        switch section {
        case .routines: "Structured Markdown practice blocks with linked tabs, method pages and segments"
        case .tabs: "Guitar Pro (.gp, .gpx, .gp5) and LilyPond (.ly) scores in your Guitar folder"
        case .videos: "Saved YouTube lessons, practice loops and playlists"
        case .audio: "Tracks that come with your books, backing tracks and songs (mp3, m4a, wav, aiff, flac)"
        case .methods: "Method books from your folder and Calibre"
        default: "Library items"
        }
    }

    private var emptyHint: String {
        switch section {
        case .routines: "Write routines as Markdown files in Routines/ with one numbered line per block."
        case .tabs: "Drop .gp, .gpx, .gp5 or LilyPond .ly files into Tabs/ (subfolders become groups)."
        case .videos: "Paste any YouTube URL above to fetch its title and start saving practice segments."
        case .audio: "Add a book's audio folder with Add files; each folder stays together."
        default: "Add files to your practice folder and rescan."
        }
    }

    private var folderName: String {
        switch section {
        case .routines: "Routines"
        case .tabs: "Tabs"
        case .methods: "Methods"
        case .videos: "Videos"
        case .audio: "Audio"
        default: "Journal"
        }
    }

    private func addVideo() {
        let trimmed = videoLink.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !addingVideo else { return }
        addingVideo = true
        Task {
            if await lib.addVideo(trimmed) != nil { videoLink = "" }
            addingVideo = false
        }
    }
}

/// Breadcrumb, New folder, Add files here and the folders inside the current one. Files dropped
/// on a crumb or a folder move there. Used by every browse page and the method shelf.
struct FolderExplorer: View {
    @Environment(LibraryModel.self) private var lib
    let section: LibrarySection
    /// The section's folder in the data folder ("Tabs", "Methods"…).
    let rootName: String
    let items: [LibraryItem]
    @Binding var folder: [String]
    @State private var naming = false
    @State private var newFolderName = ""

    var body: some View {
        let subs = subfolders(items)
        VStack(alignment: .leading, spacing: 14) {
            folderBar
            if !subs.isEmpty { folderGrid(subs) }
        }
        .alert("New folder", isPresented: $naming) {
            TextField("Name", text: $newFolderName)
            Button("Create") {
                if lib.createFolder(newFolderName, in: currentDir) != nil { folder.append(newFolderName.trimmingCharacters(in: .whitespaces)) }
                newFolderName = ""
            }
            Button("Cancel", role: .cancel) { newFolderName = "" }
        } message: {
            Text("Inside \(([rootName] + folder).joined(separator: " › ")).")
        }
        .onChange(of: section) { _, _ in folder = [] }
    }



    /// The folder being browsed, relative to the data folder.
    private var currentDir: String { ([rootName] + folder).joined(separator: "/") }

    /// Folder components of an item under its section folder; Calibre books sit in "Calibre".
    static func dir(of it: LibraryItem) -> [String] {
        if it.path.hasPrefix("/") { return ["Calibre"] }
        let parts = it.path.split(separator: "/").map(String.init)
        return Array(parts.dropFirst().dropLast())
    }

    /// Folders directly inside the current one: from the files, plus empty ones on disk.
    private func subfolders(_ all: [LibraryItem]) -> [(name: String, count: Int)] {
        _ = lib.version
        var counts: [String: Int] = [:]
        for it in all {
            let d = Self.dir(of: it)
            guard d.count > folder.count, Array(d.prefix(folder.count)) == folder else { continue }
            counts[d[folder.count], default: 0] += 1
        }
        for name in lib.subfolders(of: currentDir) where counts[name] == nil { counts[name] = 0 }
        return counts.map { ($0.key, $0.value) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var folderBar: some View {
        HStack(spacing: 6) {
            crumb(rootName, depth: 0)
            ForEach(Array(folder.enumerated()), id: \.offset) { i, name in
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Tokens.inkMuted.color)
                crumb(name, depth: i + 1)
            }
            Spacer()
            if folder.first != "Calibre" {
                Button { naming = true } label: { Label("New folder", systemImage: "folder.badge.plus") }
                    .buttonStyle(.bordered)
                if section != .videos {
                    Button { lib.presentAddPanel(into: currentDir) } label: { Label("Add files here", systemImage: "plus") }
                        .buttonStyle(.bordered)
                }
            }
        }
        .font(.ui(12, .medium))
    }

    private func crumb(_ name: String, depth: Int) -> some View {
        let here = depth == folder.count
        return Button { folder = Array(folder.prefix(depth)) } label: {
            HStack(spacing: 5) {
                if depth == 0 { Image(systemName: "folder.fill").foregroundStyle(section.hue.color) }
                Text(name).font(.ui(13, here ? .semibold : .medium))
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(here ? section.wash.color : .clear, in: .rect(cornerRadius: Radius.xs))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(here ? Tokens.inkPrimary.color : Tokens.inkMuted.color)
        .dropDestination(for: String.self) { paths, _ in
            let target = ([rootName] + folder.prefix(depth)).joined(separator: "/")
            paths.forEach { lib.move($0, to: target) }
            return !paths.isEmpty
        }
        .help(depth < folder.count ? "Go to \(name). Drop files here to move them." : name)
    }

    private func folderGrid(_ subs: [(name: String, count: Int)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
            ForEach(subs, id: \.name) { f in
                FolderTile(name: f.name, count: f.count, hue: section.hue, wash: section.wash) {
                    folder.append(f.name)
                } onDrop: { paths in
                    let target = currentDir + "/" + f.name
                    paths.forEach { lib.move($0, to: target) }
                }
            }
        }
    }
}

/// A folder in a browse page: open it, or drop library files on it to move them in.
struct FolderTile: View {
    let name: String
    let count: Int
    let hue: Token
    let wash: Token
    let open: () -> Void
    let onDrop: ([String]) -> Void
    @State private var targeted = false
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: targeted ? "folder.fill.badge.plus" : "folder.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(hue.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.hub(TypeScale.body, .semibold)).lineLimit(1)
                    Text(count == 1 ? "1 item" : "\(count) items")
                        .font(.hub(TypeScale.small))
                        .foregroundStyle(Tokens.inkMuted.color)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            .background(targeted || hover ? wash.color : Tokens.surfacePanel.color, in: .rect(cornerRadius: Radius.sm))
            .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(targeted ? hue.color : Tokens.borderHairline.color, lineWidth: targeted ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .dropDestination(for: String.self) { paths, _ in
            onDrop(paths)
            return !paths.isEmpty
        } isTargeted: { targeted = $0 }
        .help("Open \(name). Drop files here to move them in.")
    }
}

struct LibraryRow: View {
    @Environment(LibraryModel.self) private var lib
    let item: LibraryItem
    @State private var hover = false

    var body: some View {
        let open = lib.main.path == item.path
        let hue = item.kind.hue
        HStack(spacing: 12) {
            Button { lib.open(item, inSplit: NSEvent.modifierFlags.contains(.option)) } label: {
                HStack(spacing: 12) {
                    HubBadgeIcon(item.kind.symbol, hue: hue, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.hub(TypeScale.body, open ? .semibold : .medium))
                            .foregroundStyle(Tokens.inkPrimary.color)
                            .lineLimit(1)
                        Text(item.location)
                            .font(.hub(TypeScale.small))
                            .foregroundStyle(Tokens.inkMuted.color)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if !item.tags.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(item.tags.prefix(3), id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.hub(TypeScale.small, .medium))
                                    .foregroundStyle(hue.color)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(hue.wash().color, in: Capsule())
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .draggable(item.path) {
                Label(item.title, systemImage: "doc").padding(6)
            }

            if item.kind == .routine {
                Button {
                    lib.startRoutine(item.path)
                } label: {
                    HStack(spacing: 5) {
                        HubIcon("play.fill", size: 11, filled: true)
                        Text("Start")
                    }
                    .font(.hub(TypeScale.small, .semibold))
                    .foregroundStyle(Tokens.hueRoutines.color)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Tokens.washRoutines.color, in: .rect(cornerRadius: Radius.xs))
                }
                .buttonStyle(.plain)
                .help("Start this routine")
            } else if hover {
                IconButton(symbol: "columns", label: "Open beside in split view  ⌥-click") {
                    lib.open(item, inSplit: true)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(open ? hue.wash().color : (hover ? Tokens.surfaceSubtle.color.opacity(0.45) : .clear))
        .onHover { hover = $0 }
        .contextMenu { TagMenu(item: item) }
        .help("Click to open · ⌥-click to open beside")
    }
}

struct TagMenu: View {
    @Environment(LibraryModel.self) private var lib
    let item: LibraryItem

    var body: some View {
        Button("Open beside") { lib.open(item, inSplit: true) }
        Button("Edit tags…") { lib.tagEditing = item }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([lib.url(item.path)]) }
        if item.kind == .routine {
            Divider()
            Button("Start routine") { lib.startRoutine(item.path) }
        }
    }
}

extension LibraryItem: Identifiable {
    public var id: String { "\(path)#\(anchor ?? "")#\(kind)" }
}

/// Tags are kept in the files: frontmatter for Markdown, `Tags.md` for tabs and books.
struct TagSheet: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(\.dismiss) private var dismiss
    let item: LibraryItem
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tags · \(item.title)").font(.hub(TypeScale.heading, .semibold))
            TextField("alternate picking, metal, legato", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            Text(item.path.hasSuffix(".md") ? "Saved in the file’s frontmatter." : "Saved in Tags.md in your Guitar folder.")
                .font(.hub(TypeScale.small))
                .foregroundStyle(Tokens.inkMuted.color)
            let all = ((try? lib.store?.allTags()) ?? []).map(\.tag)
            if !all.isEmpty {
                Text("In use: \(all.prefix(20).joined(separator: ", "))")
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { text = ((try? lib.store?.tagsOf(path: item.path)) ?? []).joined(separator: ", ") }
    }

    private func save() {
        let tags = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        lib.write { try $0.setTags(path: item.path, tags: tags) }
        dismiss()
    }
}
