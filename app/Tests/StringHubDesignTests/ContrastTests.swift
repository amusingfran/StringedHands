import Foundation
import Testing
@testable import StringHubDesign

/// DESIGN-v3.md §2 contrast claims, checked in both appearances (WCAG AA: 4.5 text/primary icons, 3.0 graphics).
@Suite struct ContrastTests {
    static let pairs: [(Token, Token, Double)] = [
        (Tokens.inkPrimary, Tokens.surfaceCanvas, 4.5),
        (Tokens.inkPrimary, Tokens.surfacePanel, 4.5),
        (Tokens.inkPrimary, Tokens.surfaceFloating, 4.5),
        (Tokens.inkMuted, Tokens.surfaceSubtle, 4.5),
        (Tokens.inkMuted, Tokens.surfaceCanvas, 4.5),
        (Tokens.ctaFill, Tokens.surfaceCanvas, 4.5),
        (Tokens.ctaInk, Tokens.ctaFill, 4.5),
        (Tokens.accentSignal, Tokens.surfacePanel, 4.5),
        (Tokens.accentSignal, Tokens.surfaceCanvas, 4.5),
        (Tokens.accentOnFill, Tokens.accentSignal, 4.5),
        (Tokens.statusOK, Tokens.surfacePanel, 4.5),
        (Tokens.statusWarn, Tokens.surfacePanel, 4.5),
        (Tokens.statusDanger, Tokens.surfacePanel, 4.5),
        // Section chromatic hues (DESIGN v3 §2.2)
        (Tokens.hueToday, Tokens.surfaceCanvas, 4.5),
        (Tokens.hueToday, Tokens.surfacePanel, 4.5),
        (Tokens.hueRoutines, Tokens.surfaceCanvas, 4.5),
        (Tokens.hueRoutines, Tokens.surfacePanel, 4.5),
        (Tokens.hueTabs, Tokens.surfaceCanvas, 4.5),
        (Tokens.hueTabs, Tokens.surfacePanel, 4.5),
        (Tokens.hueMethods, Tokens.surfaceCanvas, 4.5),
        (Tokens.hueMethods, Tokens.surfacePanel, 4.5),
        (Tokens.hueVideos, Tokens.surfaceCanvas, 4.5),
        (Tokens.hueVideos, Tokens.surfacePanel, 4.5),
        (Tokens.hueStats, Tokens.surfaceCanvas, 4.5),
        (Tokens.hueStats, Tokens.surfacePanel, 4.5),
        (Tokens.hueTools, Tokens.surfaceCanvas, 4.5),
        (Tokens.hueTools, Tokens.surfacePanel, 4.5),
        (Tokens.notationLine, Tokens.surfaceCanvas, 3.0),
    ]

    @Test func preferencesRoundTripAndFollowSystem() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var choice = ThemeChoice(defaults: defaults)
        #expect(choice.theme(dark: false) == .studio)
        #expect(choice.theme(dark: true) == .black)
        choice.light = .clay
        choice.dark = .lagoon
        choice.save(to: defaults)
        let automatic = ThemeChoice(defaults: defaults)
        #expect(automatic.theme(dark: true) == .lagoon && automatic.theme(dark: false) == .clay)
        choice.fixed = .sky
        choice.save(to: defaults)
        #expect(ThemeChoice(defaults: defaults).theme(dark: true) == .sky)
        defaults.set("midnight", forKey: "studio.light")
        #expect(ThemeChoice(defaults: defaults).light == .studio)
    }

    @Test(arguments: StudioTheme.allCases)
    func selectedIconsAndLabels(theme: StudioTheme) {
        for (hue, wash) in [(Tokens.hueToday, Tokens.washToday), (Tokens.hueRoutines, Tokens.washRoutines),
                            (Tokens.hueTabs, Tokens.washTabs), (Tokens.hueMethods, Tokens.washMethods),
                            (Tokens.hueVideos, Tokens.washVideos), (Tokens.hueStats, Tokens.washStats),
                            (Tokens.hueTools, Tokens.washTools)] {
            let bg = theme.value(wash).over(theme.value(Tokens.surfacePanel))
            #expect(theme.value(hue).contrast(bg) >= 4.5, "Selected badge: \(theme.title), \(hue.name)")
            let row = theme.value(hue.wash(lightAlpha: 0.16, darkAlpha: 0.24)).over(theme.value(Tokens.surfacePanel))
            #expect(theme.value(hue).contrast(row) >= 4.5)
            #expect(theme.value(Tokens.accentOnFill).contrast(theme.value(hue)) >= 4.5)
        }
    }

    /// Translucent borders, composited over the surface they sit on.
    @Test(arguments: StudioTheme.allCases)
    func borderStrongIsVisible(theme: StudioTheme) {
        let bg = theme.value(Tokens.surfacePanel)
        let c = theme.value(Tokens.borderStrong).over(bg).contrast(bg)
        #expect(c >= 3.0, "border-strong (\(theme.rawValue)): \(c)")
    }

    /// Primary text remains legible over every translucent section selection wash.
    @Test(arguments: StudioTheme.allCases)
    func inkOverSelectionWashes(theme: StudioTheme) {
        let bg = theme.value(Tokens.surfacePanel)
        let ink = theme.value(Tokens.inkPrimary)
        let washes = [
            Tokens.washToday, Tokens.washRoutines, Tokens.washTabs,
            Tokens.washMethods, Tokens.washVideos, Tokens.washStats, Tokens.washTools,
        ]
        for w in washes {
            let composited = theme.value(w).over(bg)
            let c = ink.contrast(composited)
            #expect(c >= 7.0, "\(w.name) ink contrast (\(theme.rawValue)): \(c)")
        }
    }

    @Test(arguments: StudioTheme.allCases)
    func pairsMeetTheirMinimum(theme: StudioTheme) {
        for (fg, bg, min) in Self.pairs {
            let c = theme.value(fg).contrast(theme.value(bg))
            #expect(c >= min, "\(fg.name) on \(bg.name) (\(theme.rawValue)): \(c)")
        }
    }
}
