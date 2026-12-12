import AppKit
import Observation
import os
import SwiftUI

public enum StudioTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case studio, sky, clay, aloe, black, lagoon, midnight
    case loftParade, orbitVelvet, tokenFever
    /// The joke finish: a personal homepage from 2003 (silver panels, link blue, Comic Sans, a hit counter).
    case dialUp
    public var id: Self { self }
    public var title: String {
        switch self {
        case .black: "Plain black"
        case .loftParade: "Loft Parade"
        case .orbitVelvet: "Orbit Velvet"
        case .tokenFever: "Token Fever"
        case .dialUp: "Dial-up 2003"
        default: rawValue.capitalized
        }
    }
    public var isDark: Bool { [.black, .lagoon, .midnight, .orbitVelvet, .tokenFever].contains(self) }

    // A surface scale, two print inks, a primary key and a signal light for each finish.
    private struct Finish {
        let canvas, panel, subtle, card, ink, muted, key, signal: UInt32
        init(_ canvas: UInt32, _ panel: UInt32, _ subtle: UInt32, _ card: UInt32,
             _ ink: UInt32, _ muted: UInt32, _ key: UInt32, _ signal: UInt32) {
            self.canvas = canvas; self.panel = panel; self.subtle = subtle; self.card = card
            self.ink = ink; self.muted = muted; self.key = key; self.signal = signal
        }
    }
    private var finish: Finish {
        switch self {
        case .studio: Finish(0xF5F6FA,0xEAECEF,0xDFE3EC,0xFFFFFF,0x12151E,0x4E5565,0x2452D6,0x07687A)
        case .sky: Finish(0xF3FAFD,0xDCEFF8,0xC0E3F4,0xFAFDFF,0x082B44,0x35576B,0x075A84,0x075E75)
        case .clay: Finish(0xFFF4EB,0xF8E3D3,0xF8D5C9,0xFFFAF5,0x351E1A,0x65493F,0x953A21,0x81452A)
        case .aloe: Finish(0xF7F9EF,0xE9EEDB,0xDCE5C8,0xFCFDF7,0x232B10,0x485530,0x41501E,0x496526)
        case .black: Finish(0x000000,0x101010,0x202020,0x151515,0xFAFAFA,0xB4B4B4,0xA4BEFF,0x63DEDC)
        case .lagoon: Finish(0x002E30,0x003C3D,0x005457,0x003536,0xE3FFFA,0xB5E0D9,0x70EFDC,0x03DAC6)
        case .loftParade: Finish(0xFFF7F9,0xFAE5EF,0xF1D3E3,0xFFFCF5,0x361B39,0x67445C,0x922253,0x00666A)
        case .orbitVelvet: Finish(0x160F29,0x261B40,0x382C56,0x201731,0xFBF3FF,0xCCBBDF,0xD6A9FF,0x79E6D5)
        case .tokenFever: Finish(0x171310,0x29221E,0x3B3027,0x211A16,0xFFF6D6,0xDDC6A9,0xFFDC52,0xFF93B5)
        case .dialUp: Finish(0xFFFFFF,0xD4D0C8,0xC0C0C0,0xFFFFE1,0x000000,0x333333,0x0A246A,0x7A005A)
        case .midnight: Finish(0x001F3F,0x003366,0x004080,0x062746,0xF0F7FF,0xB8D4EB,0x94CAFF,0x78DDFF)
        }
    }

    public func value(_ token: Token) -> RGBA {
        let f = finish
        let base = isDark ? token.dark : token.light
        if token.name.hasSuffix("-wash") {
            let name = String(token.name.dropLast(5))
            let hue = Token(name: name == "accent" ? "accent-signal" : name, light: token.light, dark: token.dark)
            let ink = value(hue)
            // Selected badges print the same hue over their wash. Keep that text at AA.
            let alpha = min(base.a, isDark ? 0.14 : self == .studio ? 0.08 : 0.13)
            return RGBA(r: ink.r, g: ink.g, b: ink.b, a: alpha)
        }
        if self == .studio && token.name != "border-strong" { return base }
        if self == .dialUp, let hex = Self.dialUpHues[token.name] { return RGBA(hex, alpha: base.a) }
        let hex: UInt32
        switch token.name {
        case "surface-canvas": hex = f.canvas
        case "surface-panel": hex = f.panel
        case "surface-subtle": hex = f.subtle
        case "surface-floating": hex = f.card
        case "ink-primary": hex = f.ink
        case "ink-muted": hex = f.muted
        case "cta-fill": hex = f.key
        case "accent-signal": hex = f.signal
        case "border-strong": return RGBA(f.ink, alpha: isDark ? 0.53 : 0.60)
        case "border-hairline", "border-floating": hex = f.ink
        case "notation-line": hex = isDark ? 0x9FB2C1 : 0x576574
        case "neck", "nut-lane":
            switch self {
            case .sky, .midnight: hex = token.name == "neck" ? 0x233B50 : 0x182B39
            case .lagoon, .aloe: hex = token.name == "neck" ? 0x354137 : 0x25332B
            case .black: hex = token.name == "neck" ? 0x292829 : 0x191919
            default: return base
            }
        case "hue-today": hex = isDark ? 0xA1C7FF : (self == .studio ? 0x2452D6 : 0x174DA8)
        case "hue-routines": hex = isDark ? 0xFFA999 : (self == .studio ? 0xB63220 : 0x923322)
        case "hue-tabs": hex = isDark ? 0xFFD08E : (self == .studio ? 0x9E4B06 : 0x7A400A)
        case "hue-methods": hex = isDark ? 0x80E7AA : (self == .studio ? 0x0F6E40 : 0x175D37)
        case "hue-videos": hex = isDark ? 0xFFABC7 : (self == .studio ? 0xB52150 : 0x96224B)
        case "hue-stats": hex = isDark ? 0xCFB7FF : (self == .studio ? 0x6735C4 : 0x643499)
        case "status-ok": hex = isDark ? 0x87E9AB : 0x126538
        case "status-warn", "loop-region": hex = isDark ? 0xFFCB83 : 0x91400C
        case "status-danger": hex = isDark ? 0xFFAEA9 : 0xA9232B
        default: return base
        }
        return RGBA(hex, alpha: base.a)
    }

    /// Hyperlink blue, visited purple and the loud basics of 2003, each AA on white.
    private static let dialUpHues: [String: UInt32] = [
        "hue-today": 0x0000EE, "hue-routines": 0x990000, "hue-tabs": 0x6B4400, "hue-methods": 0x005A00,
        "hue-videos": 0x7A005A, "hue-stats": 0x551A8B, "status-ok": 0x005A00, "status-warn": 0x7F3200,
        "loop-region": 0xA84300, "status-danger": 0x990000,
    ]

    /// Whether the window shows Dial-up 2003 now. Thread-safe; SwiftUI views that read it follow theme changes.
    public static var dialUpActive: Bool {
        let c = ThemePreferences.shared.choice
        if let f = c.fixed { return f == .dialUp }
        let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        return !dark && c.light == .dialUp
    }

    public func color(_ token: Token) -> Color {
        let c = value(token)
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
    }
}

public struct ThemeChoice: Equatable, Sendable {
    public var fixed: StudioTheme?
    public var light: StudioTheme
    public var dark: StudioTheme
    public func theme(dark appearance: Bool) -> StudioTheme { fixed ?? (appearance ? dark : light) }

    public func save(to defaults: UserDefaults) {
        defaults.set(fixed?.rawValue, forKey: "studio.finish")
        defaults.set(light.rawValue, forKey: "studio.light")
        defaults.set(dark.rawValue, forKey: "studio.dark")
    }

    public init(defaults: UserDefaults) {
        fixed = defaults.string(forKey: "studio.finish").flatMap(StudioTheme.init)
        light = defaults.string(forKey: "studio.light").flatMap(StudioTheme.init).flatMap { $0.isDark ? nil : $0 } ?? .studio
        dark = defaults.string(forKey: "studio.dark").flatMap(StudioTheme.init).flatMap { $0.isDark ? $0 : nil } ?? .black
    }
}

/// Views track one preference snapshot. AppKit drawing callbacks can also read it safely.
@Observable public final class ThemePreferences: Sendable {
    public static let shared = ThemePreferences()
    private let state = OSAllocatedUnfairLock(initialState: ThemeChoice(defaults: .standard))
    public var choice: ThemeChoice {
        access(keyPath: \.choice)
        return state.withLock { $0 }
    }

    @MainActor public func apply(_ choice: ThemeChoice, persist: Bool = true) {
        if persist { choice.save(to: .standard) }
        if self.choice != choice {
            withMutation(keyPath: \.choice) { state.withLock { $0 = choice } }
            NotificationCenter.default.post(name: .studioThemeChanged, object: nil)
        }
        NSApp.appearance = choice.fixed.map { NSAppearance(named: $0.isDark ? .darkAqua : .aqua)! }
    }
}

public extension Notification.Name {
    static let studioThemeChanged = Notification.Name("StringHub.studioThemeChanged")
}
