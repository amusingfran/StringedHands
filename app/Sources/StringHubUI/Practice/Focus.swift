import AppKit
import StringHubDesign
import StringHubKit
import SwiftUI

/// Focus mode (decision 14): full screen (the Dock hides with it), the side columns fold, apps the
/// user picks are quit normally (each may ask to save) and offered back at the end, and an optional
/// Shortcut of the user's runs to turn on a macOS Focus. Websites are never blocked.
enum FocusMode {
    static let askedKey = "focusAskedApps"
    static let shortcutKey = "focusShortcutName"
    /// Bundle ids that usually distract, pre-ticked in the list.
    static let distracting: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "company.thebrowser.Browser", "com.microsoft.edgemac",
        "com.apple.MobileSMS", "com.apple.mail", "com.tinyspeck.slackmacgap", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram",
        "com.hnc.Discord", "com.apple.Music", "com.spotify.client", "com.apple.TV", "com.apple.news",
    ]

    @MainActor static func candidates() -> [NSRunningApplication] {
        let me = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != me && $0.bundleIdentifier != "com.apple.finder" && !$0.isTerminated }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }
}

extension SessionStore {
    public func enterFocus(closing apps: [NSRunningApplication]) {
        closedForFocus = apps.compactMap(\.bundleURL)
        for a in apps { a.terminate() }
        focus = true
        if let w = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible }), !w.styleMask.contains(.fullScreen) {
            enteredFullScreen = true
            w.toggleFullScreen(nil)
        }
        if let name = UserDefaults.standard.string(forKey: FocusMode.shortcutKey), !name.isEmpty {
            runShortcut(name)
        }
    }

    public func exitFocus() {
        focus = false
        if enteredFullScreen, let w = NSApp.windows.first(where: { $0.styleMask.contains(.fullScreen) }) {
            w.toggleFullScreen(nil)
        }
        enteredFullScreen = false
        let reopen = closedForFocus
        closedForFocus = []
        guard !reopen.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Reopen the apps you closed for focus?"
        alert.informativeText = reopen.map { $0.deletingPathExtension().lastPathComponent }.joined(separator: ", ")
        alert.addButton(withTitle: "Reopen")
        alert.addButton(withTitle: "Don’t Reopen")
        if alert.runModal() == .alertFirstButtonReturn {
            for url in reopen {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = false
                NSWorkspace.shared.openApplication(at: url, configuration: cfg)
            }
        }
    }

    private func runShortcut(_ name: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = ["run", name]
        do { try p.run() } catch { message = "Could not run the shortcut “\(name)”." }
    }
}

struct FocusAppsPanel: View {
    @Environment(SessionStore.self) private var s
    let done: () -> Void
    @State private var apps: [NSRunningApplication] = []
    @State private var picked: Set<pid_t> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HubBadgeIcon("scope", hue: Tokens.hueStats, size: 30)
                Text("Focus mode").font(.hub(TypeScale.body, .semibold))
            }
            Text("Quit these apps? They can ask to save, and you can reopen them when you leave focus.")
                .font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(apps, id: \.processIdentifier) { a in
                        Toggle(a.localizedName ?? a.bundleIdentifier ?? "App", isOn: Binding(
                            get: { picked.contains(a.processIdentifier) },
                            set: { if $0 { picked.insert(a.processIdentifier) } else { picked.remove(a.processIdentifier) } }))
                            .toggleStyle(.checkbox)
                            .font(.hub(TypeScale.small))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
            HStack {
                Button("Focus without quitting") { go([]) }.buttonStyle(.link)
                Spacer()
                PrimaryButton(title: "Quit selected and focus") { go(apps.filter { picked.contains($0.processIdentifier) }) }
            }
        }
        .padding(16)
        .frame(width: toolWidth + 40)
        .onAppear {
            apps = FocusMode.candidates()
            picked = Set(apps.filter { FocusMode.distracting.contains($0.bundleIdentifier ?? "") }.map(\.processIdentifier))
        }
    }

    private func go(_ close: [NSRunningApplication]) {
        UserDefaults.standard.set(true, forKey: FocusMode.askedKey)
        done()
        s.enterFocus(closing: close)
    }
}
