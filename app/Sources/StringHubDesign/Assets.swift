import AppKit
import CoreText
import SwiftUI

/// Bundled assets: `Contents/Resources/<folder>` in the app, the repo's `assets/<folder>` under `swift run`.
enum AssetFolder {
    static func url(_ folder: String) -> URL? {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent(folder),
            URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../../assets/\(folder.lowercased())").standardized,
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

// MARK: - Theme art

/// Pictures a theme draws with (Dial-up 2003: a sparkle tile, a construction sign, a chrome guitar).
/// Made for Stringed Hands with an image model; they ship in Resources/Themes/<theme>/.
public enum ThemeArt {
    nonisolated(unsafe) private static var cache: [String: NSImage] = [:]
    private static let lock = NSLock()

    public static func image(_ theme: String, _ name: String) -> NSImage? {
        let key = "\(theme)/\(name)"
        lock.lock(); defer { lock.unlock() }
        if let i = cache[key] { return i }
        guard let dir = AssetFolder.url("Themes"),
              let img = NSImage(contentsOf: dir.appendingPathComponent(theme).appendingPathComponent(name + ".png")) else { return nil }
        cache[key] = img
        return img
    }
}

// MARK: - Fonts (DESIGN v3 §3)

/// Space Grotesk (display, telemetry, fret numbers) and Geist (interface), registered for this process
/// only. Without the files every helper falls back to SF Pro with the same size, weight and `tnum`.
public enum HubFonts {
    public static let display = "Space Grotesk"
    public static let ui = "Geist"

    nonisolated(unsafe) private static var registered = false
    nonisolated(unsafe) private static var available: Set<String> = []
    private static let lock = NSLock()

    /// Idempotent; called by the first font lookup.
    public static func register() {
        lock.lock(); defer { lock.unlock() }
        guard !registered else { return }
        registered = true
        guard let dir = AssetFolder.url("Fonts") else { return }
        for (file, family) in [("SpaceGrotesk.ttf", display), ("Geist.ttf", ui)] {
            let url = dir.appendingPathComponent(file)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            var err: Unmanaged<CFError>?
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &err) || isAlreadyRegistered(err) {
                available.insert(family)
            }
        }
    }

    private static func isAlreadyRegistered(_ e: Unmanaged<CFError>?) -> Bool {
        guard let e = e?.takeRetainedValue() else { return false }
        return CFErrorGetCode(e) == CTFontManagerError.alreadyRegistered.rawValue
    }

    public static func isAvailable(_ family: String) -> Bool {
        register()
        lock.lock(); defer { lock.unlock() }
        return available.contains(family)
    }

    nonisolated(unsafe) private static var cache: [String: NSFont] = [:]

    /// Dial-up 2003: Comic Sans MS for headings, Verdana (a touch smaller, it runs wide) for the rest.
    /// Both ship with macOS; without them the usual faces stay.
    public static func retro(display: Bool, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let family = display ? "Comic Sans MS" : "Verdana"
        let s = display ? size : (size * 0.92).rounded()
        let key = "retro|\(family)|\(s)|\(weight.rawValue)"
        lock.lock()
        if let f = cache[key] { lock.unlock(); return f }
        lock.unlock()
        let bold = weight.rawValue >= NSFont.Weight.semibold.rawValue
        let font = NSFontManager.shared.font(withFamily: family, traits: bold ? .boldFontMask : [], weight: bold ? 9 : 5, size: s)
            ?? nsFont(display ? HubFonts.display : HubFonts.ui, size: size, weight: weight)
        lock.lock(); cache[key] = font; lock.unlock()
        return font
    }

    /// A font of `family` at the given variable weight (400…700) with tabular figures.
    public static func nsFont(_ family: String, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let key = "\(family)|\(size)|\(weight.rawValue)"
        lock.lock()
        if let f = cache[key] { lock.unlock(); return f }
        lock.unlock()
        let font = make(family, size: size, weight: weight)
        lock.lock(); cache[key] = font; lock.unlock()
        return font
    }

    private static func make(_ family: String, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let tnum: [[NSFontDescriptor.FeatureKey: Int]] = [[
            .typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector,
        ]]
        guard isAvailable(family) else {
            let sys = NSFont.systemFont(ofSize: size, weight: weight)
            let d = sys.fontDescriptor.addingAttributes([.featureSettings: tnum])
            return NSFont(descriptor: d, size: size) ?? sys
        }
        let wght = 0x7767_6874 // 'wght'
        let d = NSFontDescriptor(fontAttributes: [
            .family: family,
            .featureSettings: tnum,
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [wght: cssWeight(weight)],
        ])
        return NSFont(descriptor: d, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }

    static func cssWeight(_ w: NSFont.Weight) -> Double {
        switch w {
        case .bold, .heavy, .black: return 700
        case .semibold: return 600
        case .medium: return 500
        case .light, .thin, .ultraLight: return 400
        default: return 400
        }
    }
}

extension Font.Weight {
    var ns: NSFont.Weight {
        switch self {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }
}

// MARK: - Icons (Phosphor, MIT; see assets/icons/Phosphor-LICENSE.txt)

/// Phosphor icons as template images (outline and `-fill` variants). Call sites name the SF Symbol they
/// used before; the table maps it to Phosphor, and anything unmapped keeps the SF Symbol.
public enum HubIcons {
    static let map: [String: String] = [
        "house": "house", "house.fill": "house-fill",
        "list.number": "list-numbers", "list.bullet": "list-bullets", "list.bullet.indent": "list-bullets",
        "list.bullet.rectangle": "list-bullets", "list.and.film": "list-bullets",
        "guitars": "guitar", "books.vertical": "books", "book": "book-open", "book.closed": "book-open",
        "play.rectangle": "video", "chart.bar": "chart-bar", "chart.bar.xaxis": "chart-bar",
        "metronome": "metronome", "waveform": "waveform", "mic": "microphone", "mic.slash": "microphone-slash",
        "record.circle": "record", "record.circle.fill": "record-fill", "scope": "crosshair-simple",
        "tuningfork": "tuning-fork", "target": "target",
        "sidebar.left": "sidebar-simple", "sidebar.right": "sidebar", "square.and.pencil": "notebook",
        "magnifyingglass": "magnifying-glass", "arrow.clockwise": "arrows-clockwise",
        "folder": "folder", "folder.fill": "folder-open",
        "play.fill": "play-fill", "play": "play", "pause.fill": "pause-fill", "pause": "pause",
        "stop.fill": "stop-fill", "stop": "stop", "backward.end.fill": "skip-back-fill",
        "forward.end": "skip-forward", "forward.end.fill": "skip-forward-fill",
        "repeat": "repeat", "repeat.circle.fill": "repeat-fill", "play.circle": "play-circle",
        "minus": "minus", "plus": "plus", "ellipsis": "dots-three", "xmark": "x", "xmark.circle": "x",
        "checkmark": "check", "checkmark.circle": "check-circle", "bookmark": "bookmark-simple",
        "music.note": "music-note-simple", "music.note.list": "music-notes", "note.text": "file-text",
        "doc.plaintext": "file-text", "point.3.connected.trianglepath.dotted": "graph",
        "timer": "timer", "gearshape": "gear-six", "gearshape.fill": "gear-six-fill",
        "trash": "trash", "speaker.wave.2": "speaker-high",
        "hifispeaker": "speaker-high", "slider.horizontal.3": "sliders-horizontal", "keyboard": "keyboard",
        "info.circle": "info", "exclamationmark.triangle": "warning", "hand.tap": "hand-tap",
        "cup.and.saucer": "coffee", "eye": "eye", "circle.lefthalf.filled": "circle-half",
        "pencil": "pencil-simple", "sparkles": "sparkle", "arrow.right": "arrow-right",
        "arrow.left": "arrow-left", "chevron.left": "caret-left", "chevron.right": "caret-right",
        "chevron.down": "caret-down", "arrow.uturn.backward": "arrow-u-up-left",
        "arrow.counterclockwise": "arrow-counter-clockwise", "pianokeys": "piano-keys", "number": "hash",
        "scissors": "scissors", "arrow.right.to.line": "arrow-right", "arrow.left.to.line": "arrow-left",
        "arrow.left.square": "arrow-left", "text.badge.plus": "file-text", "safari": "compass",
        "link": "link", "square.and.arrow.up": "export", "arrow.up.forward.square": "arrow-square-out",
        "dot.radiowaves.left.and.right": "waveform", "polyrhythm": "circles-three", "grid": "squares-four",
        "bell": "bell", "calendar": "calendar-blank", "columns": "columns", "rows": "rows",
        "arrow.left.and.right.text.vertical": "rows", "tree-structure": "tree-structure",
    ]

    nonisolated(unsafe) private static var cache: [String: NSImage] = [:]
    private static let lock = NSLock()

    /// The Phosphor template image for a name (SF Symbol name or Phosphor file name), optionally in `-fill` weight.
    public static func image(_ name: String, filled: Bool = false) -> NSImage? {
        let base = map[name] ?? name
        let candidate = filled && !base.hasSuffix("-fill") ? base + "-fill" : base
        lock.lock(); defer { lock.unlock() }
        if let img = cache[candidate] { return img }
        guard let dir = AssetFolder.url("Icons") else { return nil }
        let url = dir.appendingPathComponent(candidate + ".svg")
        let fallbackURL = dir.appendingPathComponent(base + ".svg")
        let chosen = FileManager.default.fileExists(atPath: url.path) ? url : fallbackURL
        guard let img = NSImage(contentsOf: chosen) else { return nil }
        img.isTemplate = true
        cache[candidate] = img
        return img
    }
}

/// An icon at a fixed point size, tinted by the foreground style. Supports filled Phosphor variants.
public struct HubIcon: View {
    let name: String
    let size: CGFloat
    let filled: Bool

    public init(_ name: String, size: CGFloat = 16, filled: Bool = false) {
        self.name = name
        self.size = size
        self.filled = filled
    }

    public init(systemName: String, size: CGFloat = 16, filled: Bool = false) {
        self.init(systemName, size: size, filled: filled)
    }

    public var body: some View {
        if let img = HubIcons.image(name, filled: filled) {
            Image(nsImage: img).renderingMode(.template).resizable().interpolation(.high)
                .aspectRatio(contentMode: .fit).frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Image(systemName: name).font(.system(size: size * 0.9)).frame(width: size, height: size)
        }
    }
}

/// Chromatic duotone icon badge (DESIGN v3 §5.1): translucent section wash with a filled colored glyph.
public struct HubBadgeIcon: View {
    let symbol: String
    let hue: Token
    let size: CGFloat

    public init(_ symbol: String, hue: Token, size: CGFloat = 32) {
        self.symbol = symbol
        self.hue = hue
        self.size = size
    }

    public var body: some View {
        let r = (size * 0.26).rounded()
        RoundedRectangle(cornerRadius: r)
            .fill(hue.wash().color)
            .overlay(RoundedRectangle(cornerRadius: r).strokeBorder(hue.color.opacity(0.24), lineWidth: 1))
            .overlay {
                HubIcon(symbol, size: (size * 0.54).rounded(), filled: true)
                    .foregroundStyle(hue.color)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// `Label` with a Phosphor icon.
public struct HubLabel: View {
    let title: String
    let icon: String
    let filled: Bool
    public init(_ title: String, icon: String, filled: Bool = false) { self.title = title; self.icon = icon; self.filled = filled }
    public init(_ title: String, systemImage: String, filled: Bool = false) { self.init(title, icon: systemImage, filled: filled) }
    public var body: some View {
        Label { Text(title) } icon: { HubIcon(icon, size: 15, filled: filled) }
    }
}
