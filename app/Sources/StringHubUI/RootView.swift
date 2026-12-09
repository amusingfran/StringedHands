import AppKit
import PolymeterUI
import StringHubDesign
import StringHubKit
import SwiftUI

/// Main window: unified macOS 26 toolbar over floating sidebar (left), the resource in study (centre,
/// optionally split in two) and the notebook (right). ⌘K floats over everything except a playing video.
public struct RootView: View {
    @Environment(HubStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(LibraryModel.self) private var lib
    @AppStorage("showLeftColumn") private var showLeft = true
    @AppStorage("showRightColumn") private var showRight = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public var body: some View {
        let focus = session.focus
        let home = lib.main == .today && lib.split == nil
        NavigationSplitView(columnVisibility: Binding(
            get: { showLeft && !focus ? .all : .detailOnly },
            set: { v in if !focus { showLeft = v != .detailOnly } }
        )) {
            LibraryColumn()
                .navigationSplitViewColumnWidth(min: 224, ideal: Metrics.leftColumn, max: 320)
                .dropDestination(for: URL.self) { urls, _ in lib.addFiles(urls) > 0 }
        } detail: {
            VStack(spacing: 0) {
                BlockProgressLine()
                if session.breakDue && !session.anythingSounding {
                    BreakBanner()
                    Hairline()
                }
                HStack(spacing: 0) {
                    MainArea()
                        .frame(minWidth: 560)
                        .dropDestination(for: URL.self) { urls, _ in lib.addFiles(urls) > 0 }
                    if showRight && !focus && !home {
                        Hairline(vertical: true)
                        NotebookColumn()
                            .frame(width: Metrics.rightColumn)
                            .transition(.move(edge: .trailing))
                    }
                }
                .overlay(alignment: .top) {
                    if session.card != nil {
                        BlockCardView().padding(.top, 10)
                    }
                }
            }
            .background(Tokens.surfaceCanvas.color)
        }
        .modifier(SessionToolbar(showLeft: $showLeft, showRight: $showRight))
        .overlay {
            if lib.showSearch {
                SearchPanel()
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .hub, value: lib.showSearch)
        .sheet(isPresented: Binding(get: { lib.showMarkExercise }, set: { lib.showMarkExercise = $0 })) {
            if let m = lib.openMethod {
                MarkExerciseSheet(method: m)
            } else {
                Text("Open a method first.").padding(24)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in lib.refresh() }
        .onAppear { lib.refresh(force: true) }
        .onChange(of: store.fileURL) { _, u in
            guard let u else { return }
            if lib.split?.path.map({ lib.url($0).standardizedFileURL }) == u.standardizedFileURL { return }
            lib.showTab(u)
        }
        .background(Tokens.surfaceCanvas.color)
        .animation(reduceMotion ? nil : .hub, value: showLeft)
        .animation(reduceMotion ? nil : .hub, value: showRight)
        .animation(reduceMotion ? nil : .hub, value: focus)
        .foregroundStyle(Tokens.inkPrimary.color)
        .onExitCommand { if session.focus { session.exitFocus() } }
        .alert("String Hub", isPresented: Binding(get: { session.message != nil }, set: { if !$0 { session.message = nil } })) {
            Button("OK") { session.message = nil }
        } message: {
            Text(session.message ?? "")
        }
    }
}

/// The centre column: one pane, or two side by side separated by 1 pt (⌥↩ / ⌥-click opens beside).
struct MainArea: View {
    @Environment(LibraryModel.self) private var lib

    var body: some View {
        if let split = lib.split {
            HSplitView {
                ResourcePane(resource: lib.main)
                    .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: 0) {
                    HStack {
                        Text("Split view")
                            .font(.ui(12, .medium))
                            .foregroundStyle(Tokens.inkMuted.color)
                            .padding(.leading, 8)
                        Spacer()
                        IconButton(symbol: "arrow.left.square", label: "Promote to main pane") {
                            lib.main = split
                            lib.split = nil
                        }
                        IconButton(symbol: "xmark", label: "Close side pane") { lib.split = nil }
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 30)
                    .background(Tokens.surfacePanel.color)
                    Hairline()
                    ResourcePane(resource: split)
                }
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            ResourcePane(resource: lib.main)
        }
    }
}

struct ResourcePane: View {
    @Environment(SessionStore.self) private var session
    let resource: Resource

    var body: some View {
        switch resource {
        case .today: HomeView()
        case .shelf: MethodShelf()
        case .stats: StatisticsView()
        case .fretboard: FretboardTrainer()
        case .metronome: PolymeterModule().environment(session.metronome)
        case .tuner: TunerModule()
        case .markdown(let p): MarkdownPage(path: p)
        case .browse(let sec): BrowsePage(section: sec)
        case .tab: CenterColumn()
        case .method(let p, let page): MethodReader(path: p, page: page)
        case .video(let p, let seg): VideoPage(path: p, segment: seg)
        case .audio(let p): AudioPage(path: p)
        case .routine(let p): RoutinePage(path: p)
        }
    }
}

struct Hairline: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(Tokens.borderHairline.color)
            .frame(width: vertical ? Metrics.hairline : nil, height: vertical ? nil : Metrics.hairline)
    }
}

/// Flat icon button with optional active tint.
public struct IconButton: View {
    let symbol: String
    let label: String
    var active = false
    var hue: Token? = nil
    let action: () -> Void
    @State private var hover = false

    public init(symbol: String, label: String, active: Bool = false, hue: Token? = nil, action: @escaping () -> Void) {
        self.symbol = symbol; self.label = label; self.active = active; self.hue = hue; self.action = action
    }

    public var body: some View {
        let tone = hue ?? Tokens.accentPrimary
        Button(action: action) {
            HubIcon(symbol, size: 16, filled: active)
                .frame(width: 30, height: 28)
                .foregroundStyle(active ? tone.color : (hue?.color ?? Tokens.inkPrimary.color))
                .background(active ? tone.wash().color : (hover ? Tokens.surfaceSubtle.color.opacity(0.75) : .clear),
                            in: .rect(cornerRadius: Radius.xs))
                .contentShape(.rect(cornerRadius: Radius.xs))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// DESIGN v3 checkbox: 16 × 16 pt, 4.5 pt radius, 1.5 pt strong border; done fills with Cobalt.
struct HubCheckbox: View {
    let done: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 4.5)
            .fill(done ? Tokens.ctaFill.color : .clear)
            .overlay(RoundedRectangle(cornerRadius: 4.5).strokeBorder(done ? Tokens.ctaFill.color : Tokens.borderStrong.color, lineWidth: 1.5))
            .overlay { if done { HubIcon("checkmark", size: 11).foregroundStyle(Tokens.ctaInk.color) } }
            .frame(width: 16, height: 16)
    }
}

/// Inset segmented control: 7 pt track on the subtle surface, a raised floating thumb that slides smoothly.
struct HubSegmented<T: Hashable>: View {
    @Binding var selection: T
    let options: [(T, String)]
    var height: CGFloat = 28
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = o.0 == selection
                Button { withAnimation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 1)) { selection = o.0 } } label: {
                    Text(o.1)
                        .font(.hub(TypeScale.small, on ? .semibold : .medium))
                        .foregroundStyle(on ? Tokens.inkPrimary.color : Tokens.inkMuted.color)
                        .frame(maxWidth: .infinity)
                        .frame(height: height - 4)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: Radius.xs)
                                    .fill(Tokens.surfaceFloating.color)
                                    .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Tokens.surfaceSubtle.color, in: .rect(cornerRadius: Radius.sm))
    }
}

// MARK: - Track Inspector Rows (rendered inside the floating sidebar List)

struct TrackRow: View {
    @Environment(HubStore.self) private var store
    let index: Int
    let track: TrackInfo

    var body: some View {
        let selected = store.selectedTrack == index
        let silenced = store.isSilenced(index)
        HStack(spacing: 8) {
            HubIcon("guitars", size: 15, filled: selected)
                .foregroundStyle(silenced ? Tokens.inkMuted.color : Tokens.hueTabs.color)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.name.isEmpty ? "Track \(index + 1)" : track.name)
                    .font(.hub(TypeScale.body, selected ? .semibold : .regular))
                    .strikethrough(store.muted[index])
                    .foregroundStyle(silenced ? Tokens.inkMuted.color : Tokens.inkPrimary.color)
                    .lineLimit(1)
                Text("\(track.strings) str · \(track.tuning.joined(separator: " "))")
                    .font(.ui(12))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                MSToggle(letter: "M", on: store.muted[index], kind: .mute) { store.toggleMute(index) }
                MSToggle(letter: "S", on: store.soloed[index], kind: .solo) { store.toggleSolo(index) }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(selected ? Tokens.washTabs.color : .clear, in: .rect(cornerRadius: 8))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Tokens.hueTabs.color.opacity(0.25), lineWidth: 1)
            }
        }
        .contentShape(.rect(cornerRadius: 8))
        .onTapGesture { store.selectedTrack = index }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Track \(track.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Tactile M / S switches (26 × 22 pt). Never colour alone: M strikes the name, S uses warm fill + border.
struct MSToggle: View {
    enum Kind { case mute, solo }
    let letter: String
    let on: Bool
    let kind: Kind
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(letter)
                .font(.ui(12, on ? .semibold : .medium))
                .frame(width: 25, height: 22)
                .background(fill, in: .rect(cornerRadius: Radius.xs))
                .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(border, lineWidth: on && kind == .solo ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind == .mute ? "Mute" : "Solo")
        .accessibilityValue(on ? "on" : "off")
    }

    var fill: Color {
        guard on else { return .clear }
        return kind == .mute ? Tokens.surfaceSubtle.color : Tokens.statusWarn.color.opacity(0.20)
    }
    var border: Color {
        if on && kind == .solo { return Tokens.statusWarn.color }
        return Tokens.borderStrong.color
    }
}

// MARK: - Centre Tab Player

struct CenterColumn: View {
    @Environment(HubStore.self) private var store
    @Environment(LibraryModel.self) private var lib

    var body: some View {
        VStack(spacing: 0) {
            switch store.state {
            case .empty:
                EmptyState()
            case .loading(let name):
                LoadingState(name: name)
            case .error(let message):
                ErrorState(message: message)
            case .ready:
                HeaderStrip()
                Hairline()
                TabCanvas()
                Hairline()
                TransportBar()
            }
        }
        .background(Tokens.surfaceCanvas.color)
        // A tab's recording is attached once the tab is loaded (the sync needs its bar times).
        .task(id: store.state == .ready ? store.fileURL : nil) {
            if store.state == .ready { lib.tabSync.load(tab: store.fileURL) }
        }
    }
}

struct HeaderStrip: View {
    @Environment(HubStore.self) private var store

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 10) {
            HubIcon("guitars", size: 17, filled: true)
                .foregroundStyle(Tokens.hueTabs.color)
            Text(headline)
                .font(.hub(TypeScale.body, .semibold))
                .lineLimit(1)
            if !tuningLabel.isEmpty {
                Text(tuningLabel)
                    .font(.ui(12, .medium))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Tokens.surfaceSubtle.color, in: Capsule())
                    .lineLimit(1)
            }
            if let bpm = tempoLabel {
                Text(bpm)
                    .font(.ui(12, .semibold))
                    .foregroundStyle(Tokens.hueTabs.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Tokens.washTabs.color, in: Capsule())
            }
            Spacer(minLength: 8)
            Picker("Layout", selection: $store.mode) {
                Text("Page").tag(LayoutMode.page)
                Text("Line").tag(LayoutMode.line)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Layout: page or line  ⌥⌘1 / ⌥⌘2")

            Picker("Notation", selection: $store.view) {
                Text("Tab").tag(ViewKind.tab)
                Text("Rhythm tab").tag(ViewKind.tabRhythm)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Notation: tab or tab with rhythm")
        }
        .padding(.horizontal, 16)
        .frame(height: Metrics.headerStrip)
        .background(Tokens.surfacePanel.color.opacity(0.55))
    }

    var headline: String {
        guard let i = store.info else { return "" }
        return i.artist.isEmpty ? i.title : "\(i.title) · \(i.artist)"
    }

    var tuningLabel: String {
        guard let i = store.info, i.tracks.indices.contains(store.selectedTrack) else { return "" }
        let t = i.tracks[store.selectedTrack]
        return "\(t.tuning.joined(separator: " "))\(t.capo > 0 ? " · capo \(t.capo)" : "")"
    }

    var tempoLabel: String? {
        guard let i = store.info else { return nil }
        return "\(Int(i.tempoBpm.rounded())) bpm"
    }
}

struct TransportBar: View {
    @Environment(HubStore.self) private var store

    /// The sound's name, or what is happening to it while its SoundFont is not here yet.
    private var soundLabel: String {
        guard store.sound != .synthetic else { return store.sound.label }
        switch store.soundFonts.state {
        case .ready, .missing: return store.sound.label
        case .downloading(let f): return "Downloading \(Int(f * 100)) %"
        case .failed: return "Synthetic (download failed)"
        }
    }

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 8) {
            Button { store.togglePlay() } label: {
                HubIcon(store.isPlaying ? "pause.fill" : "play.fill", size: 15, filled: true)
                    .foregroundStyle(Tokens.ctaInk.color)
                    .frame(width: 34, height: 28)
                    .background(Tokens.ctaFill.color, in: .rect(cornerRadius: Radius.xs))
            }
            .buttonStyle(MonolithPress())
            .help(store.isPlaying ? "Pause  Space" : "Play  Space")
            .accessibilityLabel(store.isPlaying ? "Pause" : "Play")

            IconButton(symbol: "backward.end.fill", label: "Go to start  ↩") { store.goToStart() }

            Text(store.barLabel)
                .font(.hub(TypeScale.small, .medium))
                .frame(minWidth: 110, alignment: .leading)
                .padding(.leading, 4)

            Hairline(vertical: true).frame(height: 20)

            HStack(spacing: 2) {
                IconButton(symbol: "minus", label: "Slower  −") { store.setSpeed(store.speed - 0.05) }
                Text("\(Int((store.speed * 100).rounded())) %")
                    .font(.hub(TypeScale.small, .semibold))
                    .foregroundStyle(store.speed == 1 ? Tokens.inkPrimary.color : Tokens.hueTabs.color)
                    .frame(width: 48)
                    .accessibilityLabel("Speed \(Int((store.speed * 100).rounded())) percent")
                    .help("Playback speed")
                IconButton(symbol: "plus", label: "Faster  =") { store.setSpeed(store.speed + 0.05) }
            }

            Hairline(vertical: true).frame(height: 20)
            LoopControl()
            RecordingControl()
            Spacer(minLength: 8)

            IconButton(symbol: "metronome", label: store.click ? "Song click: on" : "Song click: off", active: store.click, hue: Tokens.hueTools) {
                store.click.toggle()
            }
            .accessibilityValue(store.click ? "on" : "off")

            Menu {
                Picker("Sound", selection: $store.sound) {
                    ForEach([SoundKind.realistic, .light, .synthetic], id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                if case .failed = store.soundFonts.state {
                    Divider()
                    Button("Download the guitar sounds again") { store.downloadSounds() }
                }
            } label: {
                HStack(spacing: 5) {
                    HubIcon("guitars", size: 15, filled: true)
                        .foregroundStyle(Tokens.hueTabs.color)
                    Text(soundLabel)
                        .font(.ui(12, .medium))
                        .foregroundStyle(Tokens.inkPrimary.color)
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(Tokens.washTabs.color, in: .rect(cornerRadius: Radius.xs))
                .contentShape(Rectangle())
            }
            // SwiftUI draws the label only with `.button` + `.plain`; `.borderlessButton` hands it to AppKit.
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(store.soundFonts.state == .ready || store.sound == .synthetic
                  ? "Sound: \(store.sound.label)"
                  : "The guitar sounds (\(SoundFonts.totalMegabytes) MB) download on first launch; the synthetic sound plays meanwhile.")
            .accessibilityLabel("Sound, \(store.sound.label)")
        }
        .padding(.horizontal, 12)
        .frame(height: Metrics.transportBar)
        .background(Tokens.surfacePanel.color)
    }
}

/// Repeat and Section. Repeat plays the piece (or the section, when one is set) over and over;
/// Section picks the bars to practise. Active state: warm tint, heavier border.
struct LoopControl: View {
    @Environment(HubStore.self) private var store
    @State private var editing = false

    var body: some View {
        HStack(spacing: 4) {
            pill(
                icon: "repeat",
                text: "Repeat",
                on: store.loopOn,
                help: store.loopStart == nil
                    ? "Repeat the whole piece  ⌥L"
                    : "Repeat the section  ⌥L"
            ) { store.toggleLoop() }
            .accessibilityLabel("Repeat")
            .accessibilityValue(store.loopOn ? "on" : "off")

            pill(
                icon: "text.line.first.and.arrowtriangle.forward",
                text: sectionLabel,
                on: store.loopStart != nil,
                help: "Practise only some bars: pick where the section starts and ends"
            ) { editing.toggle() }
            .popover(isPresented: $editing, arrowEdge: .top) { SectionEditor(done: { editing = false }) }
            .accessibilityLabel("Section, \(sectionLabel)")
        }
    }

    private var sectionLabel: String {
        guard let (a, b) = store.sectionBars else { return "Section" }
        return a == b ? "Bar \(a)" : "Bars \(a)–\(b)"
    }

    private func pill(icon: String, text: String, on: Bool, help: String, action: @escaping () -> Void) -> some View {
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
}

/// Pick the bars to practise. Applying turns Repeat on and jumps to the first bar.
struct SectionEditor: View {
    @Environment(HubStore.self) private var store
    let done: () -> Void
    @State private var from: Int = 1
    @State private var to: Int = 1

    var body: some View {
        let n = Int(store.info?.barCount ?? 1)
        VStack(alignment: .leading, spacing: 12) {
            Text("Practise a section")
                .font(.hub(TypeScale.body, .semibold))
            Text("Choose the bars to play. With Repeat on they play over and over; the tab shades the section.")
                .font(.hub(TypeScale.small))
                .foregroundStyle(Tokens.inkMuted.color)
                .fixedSize(horizontal: false, vertical: true)
            Stepper(value: $from, in: 1...max(1, n)) {
                Text("From bar \(from)").font(.hub(TypeScale.small, .medium)).monospacedDigit()
            }
            .onChange(of: from) { _, v in if to < v { to = v } }
            Stepper(value: $to, in: 1...max(1, n)) {
                Text("To bar \(to)").font(.hub(TypeScale.small, .medium)).monospacedDigit()
            }
            .onChange(of: to) { _, v in if from > v { from = v } }
            HStack(spacing: 8) {
                Button("Current bar") {
                    from = Int(store.currentBar); to = Int(store.currentBar)
                }
                Spacer()
                if store.loopStart != nil {
                    Button("Clear") { store.clearLoop(); done() }
                }
                Button("Practise") {
                    store.setLoop(bars: UInt32(from), to: UInt32(to))
                    if !store.loopOn { store.toggleLoop() }
                    done()
                }
                .keyboardShortcut(.defaultAction)
            }
            Text("Shortcuts: [ marks the start, ] the end, at the bar being played.")
                .font(.hub(TypeScale.small))
                .foregroundStyle(Tokens.inkMuted.color)
        }
        .padding(16)
        .frame(width: 300)
        .foregroundStyle(Tokens.inkPrimary.color)
        .presentationBackground(Tokens.surfacePanel.color)
        .onAppear {
            if let (a, b) = store.sectionBars { from = Int(a); to = Int(b) }
            else { from = Int(store.currentBar); to = min(n, Int(store.currentBar) + 3) }
        }
    }
}

// MARK: - Shared Buttons and States

/// DESIGN v3 primary action button: Cobalt fill, 7 pt radius, 34 pt height, optional inline keycap.
struct PrimaryButton: View {
    let title: String
    var shortcut: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).font(.hub(TypeScale.body, .semibold))
                if let shortcut {
                    Text(shortcut)
                        .font(.ui(12, .semibold))
                        .padding(.horizontal, 5).frame(height: 20)
                        .background(Tokens.ctaInk.color.opacity(0.18), in: .rect(cornerRadius: Radius.xs))
                }
            }
            .foregroundStyle(Tokens.ctaInk.color)
            .padding(.horizontal, 15)
            .frame(height: 34)
            .background(Tokens.ctaFill.color, in: .rect(cornerRadius: Radius.sm))
            .contentShape(.rect(cornerRadius: Radius.sm))
        }
        .buttonStyle(MonolithPress())
    }
}

/// Press: 0.98 scale in 60 ms, release in 130 ms (none with Reduce Motion).
struct MonolithPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.easeOut(duration: configuration.isPressed ? 0.06 : 0.13), value: configuration.isPressed)
    }
}

@MainActor
public func presentOpenPanel(_ store: HubStore) {
    let p = NSOpenPanel()
    p.allowedContentTypes = []
    p.allowsOtherFileTypes = true
    p.canChooseDirectories = false
    p.message = "Choose a tab (.gp, .gpx, .gp5) or a LilyPond exercise (.ly)"
    if p.runModal() == .OK, let url = p.url { store.open(url) }
}

struct EmptyState: View {
    @Environment(HubStore.self) private var store

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            HubBadgeIcon("guitars", hue: Tokens.hueTabs, size: 52)
            Text("Open a tab to start playing")
                .font(.hub(TypeScale.heading, .semibold))
            Text("Supports Guitar Pro (.gp, .gpx, .gp5) and LilyPond guitar exercises (.ly).")
                .font(.hub(TypeScale.small))
                .foregroundStyle(Tokens.inkMuted.color)
            PrimaryButton(title: "Open a tab or .ly file", shortcut: "⌘O") { presentOpenPanel(store) }
            if !store.recents.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("RECENT SCORES")
                        .font(.ui(11, .semibold))
                        .tracking(0.8)
                        .foregroundStyle(Tokens.inkMuted.color)
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                        .padding(.bottom, 6)
                    ForEach(Array(store.recents.enumerated()), id: \.element) { idx, url in
                        Button { store.open(url) } label: {
                            HStack(spacing: 10) {
                                HubIcon("guitars", size: 15, filled: true).foregroundStyle(Tokens.hueTabs.color)
                                Text(url.deletingPathExtension().lastPathComponent).font(.hub(TypeScale.body, .medium))
                                Spacer()
                                Text(url.pathExtension.uppercased())
                                    .font(.ui(11, .semibold))
                                    .foregroundStyle(Tokens.hueTabs.color)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Tokens.washTabs.color, in: .rect(cornerRadius: 4))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if idx < store.recents.count - 1 {
                            Hairline().padding(.leading, 40)
                        }
                    }
                }
                .frame(width: 460)
                .hubCard(tint: Tokens.hueTabs)
                .padding(.top, 8)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

struct LoadingState: View {
    let name: String
    var body: some View {
        VStack(spacing: 11) {
            Spacer()
            ForEach(0..<6, id: \.self) { _ in
                Rectangle().fill(Tokens.notationLine.color).frame(height: 1)
            }
            .opacity(0.35)
            .padding(.horizontal, 48)
            Text("Reading the time map…")
                .font(.hub(TypeScale.body))
                .foregroundStyle(Tokens.inkMuted.color)
                .padding(.top, 12)
            Spacer()
        }
        .accessibilityLabel("Opening \(name)")
    }
}

struct ErrorState: View {
    @Environment(HubStore.self) private var store
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            HubBadgeIcon("exclamationmark.triangle", hue: Tokens.statusDanger, size: 52)
            Text("Could not open this score")
                .font(.hub(TypeScale.heading, .semibold))
            Text(cleanMessage)
                .font(.hub(TypeScale.body))
                .foregroundStyle(Tokens.inkMuted.color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            PrimaryButton(title: "Choose another file") { presentOpenPanel(store) }
                .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    /// Strips raw Swift enum wrappers like `(File(message: "..."))` from user-facing descriptions.
    private var cleanMessage: String {
        var out = message
        if let r = out.range(of: "(File(message: \"") {
            let tail = out[r.upperBound...].replacingOccurrences(of: "\"))", with: "")
            out = String(out[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines) + "\n" + tail
        }
        return out
    }
}
