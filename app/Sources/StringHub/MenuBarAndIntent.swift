import AppIntents
import StringHubDesign
import StringHubKit
import StringHubUI
import SwiftUI

/// Lets the App Intent reach the running app's session.
@MainActor enum AppModel {
    static weak var session: SessionStore?
}

/// Menu-bar mini timer, shown only while a session is active.
struct MenuBarLabel: View {
    let session: SessionStore
    var body: some View {
        let v = session.view
        Text(v.map { $0.clockText } ?? "")
            .monospacedDigit()
            .accessibilityLabel("Practice session \(v?.clockText ?? "")")
    }
}

struct MenuBarTimer: View {
    @Environment(SessionStore.self) private var s
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let v = s.view {
                Text(v.title).font(.hub(TypeScale.body, .semibold))
                Text(v.clockText).font(.hub(TypeScale.display, .semibold).monospacedDigit())
                if v.guided, let next = v.nextTitle { Label(next, systemImage: "arrow.right").foregroundStyle(Tokens.inkMuted.color) }
            }
            HStack {
                IconButton(symbol: s.isRunning ? "pause.fill" : "play.fill", label: s.isRunning ? "Pause" : "Resume") { s.togglePause() }
                if s.view?.guided == true { IconButton(symbol: "forward.end.fill", label: "Next block") { s.skip() } }
                Spacer()
                IconButton(symbol: "stop.fill", label: "End session") { s.endSession() }
            }
        }
        .font(.hub(TypeScale.small))
        .padding(14)
        .frame(width: 260)
    }
}

/// "Start Session" for Shortcuts and Spotlight: opens Stringed Hands and starts a free session.
struct StartSessionIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Session"
    static let description = IntentDescription("Opens Stringed Hands and starts a free practice session.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        if let s = AppModel.session, !s.isActive { s.startFree() }
        return .result()
    }
}

struct HubShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartSessionIntent(), phrases: ["Start a session in \(.applicationName)", "Practice with \(.applicationName)"],
                    shortTitle: "Start Session", systemImageName: "timer")
    }
}
