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

    /// Translucent borders, composited over the surface they sit on.
    @Test(arguments: [false, true])
    func borderStrongIsVisible(dark: Bool) {
        let bg = Tokens.surfacePanel.resolved(dark: dark)
        let c = Tokens.borderStrong.resolved(dark: dark).over(bg).contrast(bg)
        #expect(c >= 1.6, "border-strong (\(dark ? "dark" : "light")): \(c)")
    }

    /// Primary text remains legible over every translucent section selection wash.
    @Test(arguments: [false, true])
    func inkOverSelectionWashes(dark: Bool) {
        let bg = Tokens.surfacePanel.resolved(dark: dark)
        let ink = Tokens.inkPrimary.resolved(dark: dark)
        let washes = [
            Tokens.washToday, Tokens.washRoutines, Tokens.washTabs,
            Tokens.washMethods, Tokens.washVideos, Tokens.washStats, Tokens.washTools,
        ]
        for w in washes {
            let composited = w.resolved(dark: dark).over(bg)
            let c = ink.contrast(composited)
            #expect(c >= 7.0, "\(w.name) ink contrast (\(dark ? "dark" : "light")): \(c)")
        }
    }

    @Test(arguments: [false, true])
    func pairsMeetTheirMinimum(dark: Bool) {
        for (fg, bg, min) in Self.pairs {
            let c = fg.resolved(dark: dark).contrast(bg.resolved(dark: dark))
            #expect(c >= min, "\(fg.name) on \(bg.name) (\(dark ? "dark" : "light")): \(c)")
        }
    }
}
