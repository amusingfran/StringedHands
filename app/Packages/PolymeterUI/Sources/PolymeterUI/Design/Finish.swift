import StringHubDesign
import SwiftUI

// The instrument's design tokens. Polymeter is drawn as one physical object:
// a moulded body, a dark sunken display, keys that travel, lamps that light.
// A *finish* is the whole object in one colourway (body, print and signal
// colour chosen together), not a palette to mix and match.

public enum FinishID: String, CaseIterable, Identifiable, Sendable {
    case auto, bone, graphite, midnight, clay, lemon

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "Match the system"
        case .bone: "Bone"
        case .graphite: "Graphite"
        case .midnight: "Midnight"
        case .clay: "Clay"
        case .lemon: "Lemon"
        }
    }

    public func resolve(dark: Bool) -> Finish {
        switch self {
        case .auto: dark ? .graphite : .bone
        case .bone: .bone
        case .graphite: .graphite
        case .midnight: .midnight
        case .clay: .clay
        case .lemon: .lemon
        }
    }
}

public struct Finish: Equatable, Sendable {
    /// Moulded body.
    public var body: Color
    /// Body where it faces the light (top-left) and where it turns away.
    public var bodyLit: Color
    public var bodyShade: Color
    /// Floor of channels cut into the body (fader slots, pad wells).
    public var well: Color
    /// Key caps.
    public var key: Color
    public var keyLit: Color
    public var keyShade: Color
    /// Silkscreen print on the body, strong and faint.
    public var ink: Color
    public var inkDim: Color
    /// Print on key caps.
    public var keyInk: Color
    /// The one signal colour: play lamp, knob pointer, selection.
    public var signal: Color
    /// Text on top of the signal colour.
    public var onSignal: Color
    /// Sunken display: always dark glass, like the real thing.
    public var screen: Color
    public var screenInk: Color
    public var screenDim: Color
    /// Strength of drop shadows (darker bodies need more).
    public var shadow: Double
    /// Strength of the lit edge.
    public var gleam: Double
    public var isDark: Bool

    public static let bone = Finish(
        body: Color(hex: 0xE3DFD5), bodyLit: Color(hex: 0xF3F0E8), bodyShade: Color(hex: 0xC9C4B8),
        well: Color(hex: 0xB9B4A8),
        key: Color(hex: 0xEFECE4), keyLit: Color(hex: 0xFBF9F3), keyShade: Color(hex: 0xD5D0C4),
        ink: Color(hex: 0x24231F), inkDim: Color(hex: 0x7A766B), keyInk: Color(hex: 0x24231F),
        signal: Color(hex: 0xF2541B), onSignal: Color(hex: 0xFFF6EE),
        screen: Color(hex: 0x131416), screenInk: Color(hex: 0xF1EEE5), screenDim: Color(hex: 0x86847D),
        shadow: 0.30, gleam: 0.85, isDark: false
    )

    public static let graphite = Finish(
        body: Color(hex: 0x2B2C30), bodyLit: Color(hex: 0x3A3B40), bodyShade: Color(hex: 0x1F2023),
        well: Color(hex: 0x18191B),
        key: Color(hex: 0x3F4046), keyLit: Color(hex: 0x51535A), keyShade: Color(hex: 0x2E2F34),
        ink: Color(hex: 0xE4E1D8), inkDim: Color(hex: 0x8E8C86), keyInk: Color(hex: 0xECE9E1),
        signal: Color(hex: 0xFF6A2B), onSignal: Color(hex: 0x1B0B03),
        screen: Color(hex: 0x0C0D0E), screenInk: Color(hex: 0xF1EEE5), screenDim: Color(hex: 0x7E7C76),
        shadow: 0.55, gleam: 0.22, isDark: true
    )

    public static let midnight = Finish(
        body: Color(hex: 0x1C2A4A), bodyLit: Color(hex: 0x293B63), bodyShade: Color(hex: 0x131D35),
        well: Color(hex: 0x0E1629),
        key: Color(hex: 0x2B3D68), keyLit: Color(hex: 0x3A5083), keyShade: Color(hex: 0x1E2C4E),
        ink: Color(hex: 0xE8ECF6), inkDim: Color(hex: 0x8794B4), keyInk: Color(hex: 0xEEF1FA),
        signal: Color(hex: 0xFFB01F), onSignal: Color(hex: 0x231600),
        screen: Color(hex: 0x070A12), screenInk: Color(hex: 0xEEF1FA), screenDim: Color(hex: 0x7582A2),
        shadow: 0.55, gleam: 0.25, isDark: true
    )

    public static let clay = Finish(
        body: Color(hex: 0xC4533A), bodyLit: Color(hex: 0xD96A50), bodyShade: Color(hex: 0xA5412B),
        well: Color(hex: 0x8C3522),
        key: Color(hex: 0xF0E6D2), keyLit: Color(hex: 0xFBF4E4), keyShade: Color(hex: 0xD6CAB2),
        ink: Color(hex: 0xFBF0DC), inkDim: Color(hex: 0xF0C3B0), keyInk: Color(hex: 0x3A1A12),
        signal: Color(hex: 0x1F1A17), onSignal: Color(hex: 0xFBF0DC),
        screen: Color(hex: 0x170F0C), screenInk: Color(hex: 0xFBF0DC), screenDim: Color(hex: 0x9C8478),
        shadow: 0.40, gleam: 0.35, isDark: false
    )

    public static let lemon = Finish(
        body: Color(hex: 0xEBCB3A), bodyLit: Color(hex: 0xF7DD5E), bodyShade: Color(hex: 0xCDAE22),
        well: Color(hex: 0xB3961A),
        key: Color(hex: 0x26241E), keyLit: Color(hex: 0x3B3830), keyShade: Color(hex: 0x15140F),
        ink: Color(hex: 0x1F1D17), inkDim: Color(hex: 0x4E450E), keyInk: Color(hex: 0xF6EFD2),
        signal: Color(hex: 0xE23A22), onSignal: Color(hex: 0xFFF3E8),
        screen: Color(hex: 0x12110D), screenInk: Color(hex: 0xF6EFD2), screenDim: Color(hex: 0x8B8672),
        shadow: 0.34, gleam: 0.55, isDark: false
    )
}

/// Lamp colours for layers. They always sit on dark glass (the display, or a
/// dark lens on the body), so one set works on every finish.
public enum Lamp {
    public static let hex: [UInt32] = [
        0xFF6A2B, 0x4F8DFF, 0xB8F03C, 0xFF5FA8, 0xFFD23C, 0x3CE0D0, 0xFF4B3E, 0xF1EEE5,
    ]

    public static func color(_ index: Int) -> Color {
        Color(hex: hex[((index % hex.count) + hex.count) % hex.count])
    }

    public static var count: Int { hex.count }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

// MARK: Environment

private struct FinishKey: EnvironmentKey {
    static let defaultValue = Finish.graphite
}

extension EnvironmentValues {
    public var finish: Finish {
        get { self[FinishKey.self] }
        set { self[FinishKey.self] = newValue }
    }
}

// MARK: Type (DESIGN v3: unified with String Hub's Space Grotesk + Geist)

/// Three voices unified with String Hub: Space Grotesk tabular numerals for readings,
/// Geist Semibold for technical silkscreen labels, and Geist Medium/Semibold for layer names.
public enum Face {
    public static func numeral(_ size: CGFloat) -> Font {
        .display(size, .bold)
    }

    public static func silk(_ size: CGFloat = 10) -> Font {
        .ui(max(size, 10), .semibold)
    }

    public static func name(_ size: CGFloat = 13) -> Font {
        .ui(size, .semibold)
    }
}

/// Text printed on the body: small capitals, widely tracked.
public struct Silk: View {
    @Environment(\.finish) private var finish
    let text: String
    var size: CGFloat = 9.5
    var dim = true

    public init(_ text: String, size: CGFloat = 9.5, dim: Bool = true) {
        self.text = text
        self.size = size
        self.dim = dim
    }

    public var body: some View {
        Text(text.uppercased())
            .font(Face.silk(size))
            .tracking(size * 0.14)
            .foregroundStyle(dim ? finish.inkDim : finish.ink)
            .lineLimit(1)
            .fixedSize()
    }
}
