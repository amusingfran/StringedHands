import AppKit
import os
import SwiftUI

/// DESIGN-v3.md tokens ("Estudio Cromático"). Every colour has a light and a dark value and resolves
/// with the system appearance; nothing else in the app hard-codes a colour. Existing v1/v2 names are
/// preserved so parallel modules (Fretboard) compile unchanged.
public struct RGBA: Sendable, Hashable {
    public let r, g, b, a: Double
    public init(_ hex: UInt32, alpha: Double = 1) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
        a = alpha
    }
    /// WCAG relative luminance.
    public var luminance: Double {
        func ch(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)
    }
    /// This colour composited over an opaque background.
    public func over(_ bg: RGBA) -> RGBA {
        func mix(_ f: Double, _ b: Double) -> Double { f * a + b * (1 - a) }
        return RGBA(r: mix(r, bg.r), g: mix(g, bg.g), b: mix(b, bg.b))
    }
    init(r: Double, g: Double, b: Double, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    public func contrast(_ o: RGBA) -> Double {
        let (l1, l2) = (max(luminance, o.luminance), min(luminance, o.luminance))
        return (l1 + 0.05) / (l2 + 0.05)
    }
}

public struct Token: Sendable, Hashable {
    private struct ColorKey: Hashable {
        let token: Token
        let light: StudioTheme
        let dark: StudioTheme
    }
    private static let colors = OSAllocatedUnfairLock(initialState: [ColorKey: NSColor]())

    public let name: String
    public let light: RGBA
    public let dark: RGBA

    public init(name: String, light: RGBA, dark: RGBA) {
        self.name = name
        self.light = light
        self.dark = dark
    }

    public var nsColor: NSColor {
        let choice = ThemePreferences.shared.choice
        let key = ColorKey(token: self, light: choice.theme(dark: false), dark: choice.theme(dark: true))
        return Self.colors.withLock { cache in
            if let color = cache[key] { return color }
            let light = key.light.value(self), dark = key.dark.value(self)
            let color = NSColor(name: nil) { appearance in
                let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
                return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a)
            }
            cache[key] = color
            return color
        }
    }
    public var color: Color { Color(nsColor: nsColor) }
    public func resolved(dark isDark: Bool) -> RGBA { ThemePreferences.shared.choice.theme(dark: isDark).value(self) }

    /// Translucent wash derived from this hue (for menu highlights, badges and active pills).
    public func wash(lightAlpha: Double = 0.14, darkAlpha: Double = 0.20) -> Token {
        Token(
            name: "\(name)-wash",
            light: RGBA(r: light.r, g: light.g, b: light.b, a: lightAlpha),
            dark: RGBA(r: dark.r, g: dark.g, b: dark.b, a: darkAlpha)
        )
    }
}

public enum Tokens {
    // DESIGN v3 §2.1. Surfaces and borders
    public static let surfacePanel = Token(name: "surface-panel", light: RGBA(0xEAECEF), dark: RGBA(0x161921))
    public static let surfaceCanvas = Token(name: "surface-canvas", light: RGBA(0xF5F6FA), dark: RGBA(0x101217))
    public static let surfaceSubtle = Token(name: "surface-subtle", light: RGBA(0xDFE3EC), dark: RGBA(0x1E232E))
    public static let surfaceFloating = Token(name: "surface-floating", light: RGBA(0xFFFFFF), dark: RGBA(0x191D26))
    public static let scrimBackdrop = Token(name: "scrim-backdrop", light: RGBA(0x0E121C, alpha: 0.20), dark: RGBA(0x04060A, alpha: 0.48))
    public static let borderHairline = Token(name: "border-hairline", light: RGBA(0x121621, alpha: 0.09), dark: RGBA(0xFFFFFF, alpha: 0.08))
    public static let borderStrong = Token(name: "border-strong", light: RGBA(0x121621, alpha: 0.25), dark: RGBA(0xFFFFFF, alpha: 0.20))
    public static let borderFloating = Token(name: "border-floating", light: RGBA(0x121621, alpha: 0.13), dark: RGBA(0xFFFFFF, alpha: 0.14))

    // Ink, Cobalt primary buttons, telemetry accent, semantic states
    public static let inkPrimary = Token(name: "ink-primary", light: RGBA(0x12151E), dark: RGBA(0xEFF2F8))
    public static let inkMuted = Token(name: "ink-muted", light: RGBA(0x4E5565), dark: RGBA(0x969FB0))
    public static let ctaFill = Token(name: "cta-fill", light: RGBA(0x2452D6), dark: RGBA(0x5E8BFF))
    public static let ctaInk = Token(name: "cta-ink", light: RGBA(0xFFFFFF), dark: RGBA(0x071024))
    public static let accentSignal = Token(name: "accent-signal", light: RGBA(0x07687A), dark: RGBA(0x30C7E0))
    public static let accentWash = Token(name: "accent-wash", light: RGBA(0x07687A, alpha: 0.13), dark: RGBA(0x30C7E0, alpha: 0.19))
    public static let statusOK = Token(name: "status-ok", light: RGBA(0x0E7A3E), dark: RGBA(0x3CCB7F))
    public static let statusWarn = Token(name: "status-warn", light: RGBA(0xA84306), dark: RGBA(0xF5A524))
    public static let statusDanger = Token(name: "status-danger", light: RGBA(0xC92A2A), dark: RGBA(0xFF6B63))

    // DESIGN v3 §2.2. Section hues (all >= 5.0:1 against canvas & panel in light and dark)
    public static let hueToday = Token(name: "hue-today", light: RGBA(0x2452D6), dark: RGBA(0x6895FF))
    public static let hueRoutines = Token(name: "hue-routines", light: RGBA(0xB63220), dark: RGBA(0xFF7661))
    public static let hueTabs = Token(name: "hue-tabs", light: RGBA(0x9E4B06), dark: RGBA(0xF6A73A))
    public static let hueMethods = Token(name: "hue-methods", light: RGBA(0x0F6E40), dark: RGBA(0x3ED389))
    public static let hueVideos = Token(name: "hue-videos", light: RGBA(0xB52150), dark: RGBA(0xFF6C99))
    public static let hueStats = Token(name: "hue-stats", light: RGBA(0x6735C4), dark: RGBA(0xA88BFA))
    public static let hueTools = accentSignal

    public static let washToday = hueToday.wash(lightAlpha: 0.14, darkAlpha: 0.22)
    public static let washRoutines = hueRoutines.wash(lightAlpha: 0.14, darkAlpha: 0.20)
    public static let washTabs = hueTabs.wash(lightAlpha: 0.14, darkAlpha: 0.20)
    public static let washMethods = hueMethods.wash(lightAlpha: 0.14, darkAlpha: 0.20)
    public static let washVideos = hueVideos.wash(lightAlpha: 0.14, darkAlpha: 0.20)
    public static let washStats = hueStats.wash(lightAlpha: 0.14, darkAlpha: 0.20)
    public static let washTools = accentWash

    /// Backwards-compatible aliases kept for parallel modules.
    public static let accentPrimary = accentSignal
    public static let accentOnFill = Token(name: "accent-on-fill", light: RGBA(0xFFFFFF), dark: RGBA(0x0B0D10))

    // Notation and cursor
    public static let notationLine = Token(name: "notation-line", light: RGBA(0x68707E), dark: RGBA(0x5A6372))
    public static let notationKnockout = surfaceCanvas
    public static let cursorLine = accentSignal
    public static let cursorBand = accentWash
    public static let pdfDarkPaper = RGBA(0x12151B)
    public static let pdfDarkInk = RGBA(0xE6EAF0)
    public static let loopRegion = Token(name: "loop-region", light: RGBA(0xA84306, alpha: 0.09), dark: RGBA(0xF5A524, alpha: 0.12))
}

/// Micro-radii (DESIGN v3).
public enum Radius {
    public static let xs: CGFloat = 5
    public static let sm: CGFloat = 7
    public static let md: CGFloat = 9
    public static let lg: CGFloat = 12
}

/// Type scale: three interface sizes plus focal readouts.
public enum TypeScale {
    public static let display: CGFloat = 36
    public static let heading: CGFloat = 18
    public static let body: CGFloat = 15
    public static let small: CGFloat = 13
}

public enum Metrics {
    public static let sessionBar: CGFloat = 48
    public static let headerStrip: CGFloat = 38
    public static let transportBar: CGFloat = 44
    public static let leftColumn: CGFloat = 252
    public static let rightColumn: CGFloat = 290
    public static let leftColumnRange: ClosedRange<CGFloat> = 224...320
    public static let trafficLightReserve: CGFloat = 76
    public static let hairline: CGFloat = 1
    /// Layout transitions: 160–200 ms, cubic-bezier(0.22, 1, 0.36, 1); none with Reduce Motion.
    public static let transition: Double = 0.18
}

public extension Animation {
    static var hub: Animation { .timingCurve(0.22, 1, 0.36, 1, duration: Metrics.transition) }
}

public extension Font {
    /// Interface text: Geist under 18 pt, Space Grotesk from 18 pt up (headings, clock, BPM, tuner).
    /// Tabular figures everywhere.
    static func hub(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        if StudioTheme.dialUpActive { return Font(HubFonts.retro(display: size >= TypeScale.heading, size: size, weight: weight.ns)) }
        return Font(HubFonts.nsFont(size >= TypeScale.heading ? HubFonts.display : HubFonts.ui, size: size, weight: weight.ns))
    }
    /// Space Grotesk at any size (fret numbers, readouts, metric cards).
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        if StudioTheme.dialUpActive { return Font(HubFonts.retro(display: true, size: size, weight: weight.ns)) }
        return Font(HubFonts.nsFont(HubFonts.display, size: size, weight: weight.ns))
    }
    /// Geist at any size (EPUB prose, dense rows, small-caps group headers).
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        if StudioTheme.dialUpActive { return Font(HubFonts.retro(display: false, size: size, weight: weight.ns)) }
        return Font(HubFonts.nsFont(HubFonts.ui, size: size, weight: weight.ns))
    }
}

public extension View {
    /// Toolbar and floating panels: glass in a rounded rect.
    func hubGlass(radius: CGFloat = Radius.lg, interactive: Bool = false) -> some View {
        glassEffect(interactive ? .regular.interactive() : .regular, in: .rect(cornerRadius: radius))
    }
    /// Floating surface (popovers, ⌘K, end-of-block card) with perimeter ring and elevation shadow.
    func hubFloating(radius: CGFloat = Radius.lg) -> some View {
        background(Tokens.surfaceFloating.color, in: .rect(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Tokens.borderFloating.color, lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 16, y: 10)
    }
    /// Bento studio card (DESIGN v3 §5.2): floating card fill with crisp 1 pt hairline border and optional tint rim.
    func hubCard(radius: CGFloat = Radius.lg, tint: Token? = nil) -> some View {
        background(Tokens.surfaceFloating.color, in: .rect(cornerRadius: radius))
            .overlay(
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(tint.map { $0.color.opacity(0.22) } ?? Tokens.borderHairline.color, lineWidth: 1)
            )
    }
}
