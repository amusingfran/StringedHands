import AppKit
import StringHubDesign
import StringHubKit
import StringHubUI
import SwiftUI

// Files opened from Finder (or passed on the command line, which AppKit turns into open events)
// arrive through `onOpenURL`: implementing `application(_:open:)` here would stop SwiftUI from
// creating the window at launch.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        ThemePreferences.shared.apply(ThemePreferences.shared.choice, persist: false)
        // Dial-up 2003's hit counter: every launch is a visit.
        let d = UserDefaults.standard
        d.set(d.integer(forKey: "visits") + 1, forKey: "visits")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct StringHubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store: HubStore
    @State private var session: SessionStore
    @State private var controls: ControlsStore
    @State private var library: LibraryModel
    @AppStorage("showRightColumn") private var showRight = false
    @AppStorage("showLeftColumn") private var showLeft = true
    @State private var opened = false

    init() {
        let hub = HubStore()
        _store = State(initialValue: hub)
        let session = SessionStore(hub: hub)
        let controls = ControlsStore()
        controls.perform = { [weak session] in session?.perform($0) }
        _session = State(initialValue: session)
        _controls = State(initialValue: controls)
        _library = State(initialValue: LibraryModel(session: session))
        AppModel.session = session
        OutputChoice.restore()
    }

    var body: some Scene {
        Window("Stringed Hands", id: "main") {
            RootView()
                .tint(Tokens.ctaFill.color)
                .environment(store)
                .environment(session)
                .environment(controls)
                .environment(library)
                .frame(minWidth: 900, minHeight: 600)
                .onAppear(perform: start)
                .onOpenURL { url in
                    guard url.isFileURL else { return }
                    opened = true
                    store.open(url)
                    autoplay()
                }
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .handlesExternalEvents(matching: ["*"])
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1280, height: 820)
        .commands { HubCommands(store: store, session: session, controls: controls, library: library, showLeft: $showLeft, showRight: $showRight) }

        Settings {
            SettingsView()
                .tint(Tokens.ctaFill.color)
                .environment(store)
                .environment(session)
                .environment(controls)
                .environment(library)
        }

        MenuBarExtra(isInserted: Binding(get: { session.view != nil && session.isActive }, set: { _ in })) {
            MenuBarTimer().environment(session)
        } label: {
            MenuBarLabel(session: session)
        }
        .menuBarExtraStyle(.window)
    }

    private func start() {
        // `swift run StringHub <file>`: if AppKit did not already deliver it as an open event.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !opened, let path = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) else { return }
            opened = true
            store.open(URL(fileURLWithPath: path))
            autoplay()
        }
    }

    /// `--play`: start playback once loaded (used for CPU measurements).
    private func autoplay() {
        guard CommandLine.arguments.contains("--play") else { return }
        Task { @MainActor in
            while store.state != .ready { try? await Task.sleep(for: .milliseconds(50)) }
            store.play()
        }
    }
}

struct HubCommands: Commands {
    let store: HubStore
    let session: SessionStore
    let controls: ControlsStore
    let library: LibraryModel
    @Binding var showLeft: Bool
    @Binding var showRight: Bool

    private func item(_ title: String, _ a: HubAction, disabled: Bool = false) -> some View {
        Button(title) { controls.run(a) }
            .keyboardShortcut(controls.shortcut(a))
            .disabled(disabled)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open…") { presentOpenPanel(store) }.keyboardShortcut("o")
            if !store.recents.isEmpty {
                Menu("Open Recent") {
                    ForEach(store.recents, id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) { store.open(url) }
                    }
                }
            }
        }
        CommandMenu("Library") {
            Button("Search…") { library.showSearch = true }.keyboardShortcut("k")
            Button("Home") { library.show(.today) }.keyboardShortcut("0", modifiers: [.command, .shift])
            Button("Methods Shelf") { library.show(.shelf) }
            Button("Import Practice Pack…") { library.presentPackPanel() }
            Divider()
            Button("Mark Exercise…") { library.showMarkExercise = true }
                .keyboardShortcut("b")
                .disabled(library.openMethod == nil)
            Button("Close Side Pane") { library.split = nil }
                .keyboardShortcut("w", modifiers: [.command, .option])
                .disabled(library.split == nil)
            Divider()
            Button("Technique Map") { library.openTechniqueMap() }
            Button("Rescan Library") { library.refresh(force: true) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }
        CommandMenu("Playback") {
            let track = library.audioInFront
            let ready = store.document != nil
            item((track ? library.audio.isPlaying : store.isPlaying) ? "Pause" : "Play", .playPause, disabled: !ready && !track)
            item("Go to Start", .goToStart, disabled: !ready && !track)
            item("Previous Bar", .previousBar, disabled: !ready)
            item("Next Bar", .nextBar, disabled: !ready)
            item(store.click ? "Turn Song Click Off" : "Turn Song Click On", .songClick, disabled: !ready)
            Divider()
            item("Slower", .slower, disabled: !ready && !track)
            item("Faster", .faster, disabled: !ready && !track)
            Divider()
            item("Set Section Start", .loopStart, disabled: !ready)
            item("Set Section End", .loopEnd, disabled: !ready)
            item(store.loopOn ? "Turn Repeat Off" : "Turn Repeat On", .loopToggle, disabled: store.document == nil)
        }
        CommandMenu("Practice") {
            Button(session.isActive ? "End Session" : "Start Free Session") {
                if session.isActive { session.endSession() } else { session.startFree() }
            }
            Button("New Quick Routine…") { session.showRoutine = true }
            item(session.isRunning ? "Pause Session" : "Resume Session", .sessionPause, disabled: !session.isActive)
            item("Next Block", .nextBlock, disabled: session.view?.guided != true)
            Divider()
            item(session.metronome.isPlaying ? "Stop Metronome" : "Start Metronome", .metronome)
            item("Tap Tempo", .tap)
            item(session.tuner.isRecording ? "Stop Recording" : "Record", .record)
            Divider()
            item(session.focus ? "Leave Focus" : "Focus Mode", .focus)
        }
        CommandGroup(after: .sidebar) {
            Button(showLeft ? "Hide Library" : "Show Library") { showLeft.toggle() }
                .keyboardShortcut("s", modifiers: [.command, .control])
            item(showRight ? "Hide Notebook" : "Show Notebook", .notebook)
            Divider()
            Button("Page Layout") { store.mode = .page }
                .keyboardShortcut("1", modifiers: [.command, .option])
            Button("Line Layout") { store.mode = .line }
                .keyboardShortcut("2", modifiers: [.command, .option])
            Divider()
            Button("Zoom In") { store.zoom += 0.1 }.keyboardShortcut("+")
            Button("Zoom Out") { store.zoom -= 0.1 }.keyboardShortcut("-")
            Button("Actual Size") { store.zoom = 1 }.keyboardShortcut("0")
        }
    }
}
