import Foundation

// Editable, Codable project model. Value types with stable ids so SwiftUI can
// diff and animate them; converted to the Rust-facing `ProgramSpec` on demand.

/// State of one click of a pattern. Three states only: accented, normal or
/// silent.
public enum AccentLevel: Int, Codable, CaseIterable, Sendable {
    case silent, normal, strong

    /// Order used when a cell is clicked: normal → accent → silent → normal.
    public var next: AccentLevel {
        switch self {
        case .normal: .strong
        case .strong: .silent
        case .silent: .normal
        }
    }
}

public struct Fraction: Codable, Equatable, Hashable, Sendable {
    public var num: Int
    public var den: Int

    public init(_ num: Int, _ den: Int = 1) {
        let d = max(den, 1)
        let g = Fraction.gcd(abs(num), d)
        self.num = max(num, 0) / max(g, 1)
        self.den = d / max(g, 1)
    }

    public var value: Double { Double(num) / Double(den) }
    var spec: RatioSpec { RatioSpec(num: UInt64(max(num, 0)), den: UInt64(max(den, 1))) }

    static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
    static func lcm(_ a: Int, _ b: Int) -> Int { a == 0 || b == 0 ? 0 : a / gcd(a, b) * b }

    /// Least common multiple of two fractions: lcm(nums) / gcd(dens).
    public static func lcm(_ a: Fraction, _ b: Fraction) -> Fraction {
        Fraction(lcm(a.num, b.num), gcd(a.den, b.den))
    }

    public var display: String { den == 1 ? "\(num)" : "\(num)/\(den)" }
}

/// One voice of the metronome. The model is deliberately linear:
/// **pulses** per bar → each pulse split into **subdivisions** → every
/// resulting click has a **level** (accent, normal, silent) in the pattern.
public struct LayerModel: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    /// Pulses in one cycle of this layer.
    public var pulses: Int
    /// True (polyrhythm): the pulses are spread evenly across the bar, so 3
    /// pulses in a 4-beat bar give 3 against 4. False (polymeter): each pulse
    /// lasts one beat, so the layer has its own cycle of `pulses` beats.
    public var fitsBar: Bool
    /// Clicks per pulse (1 = the pulse alone).
    public var subdiv: Int
    /// Level of each click: `pulses * subdiv` cells, pulse first.
    public var pattern: [AccentLevel]
    public var sound: Int
    public var subSound: Int
    public var gain: Double
    public var pan: Double
    public var muted: Bool
    public var colorIndex: Int
    /// Swing in percent, 50 (straight) to 75.
    public var swing: Int
    /// Humanize in percent of the click spacing, 0 to 25.
    public var humanize: Int

    public static let pulseRange = 1...32
    public static let subdivRange = 1...8
    public static let swingRange = 50...75
    public static let humanizeRange = 0...25

    public init(
        name: String = "Layer", pulses: Int = 4, fitsBar: Bool = true, subdiv: Int = 1,
        sound: Int = 0, subSound: Int = 1, gain: Double = 1, pan: Double = 0, colorIndex: Int = 0
    ) {
        self.name = name
        self.pulses = pulses
        self.fitsBar = fitsBar
        self.subdiv = subdiv
        self.pattern = Self.defaultPattern(pulses: pulses, subdiv: subdiv)
        self.sound = sound
        self.subSound = subSound
        self.gain = gain
        self.pan = pan
        self.muted = false
        self.colorIndex = colorIndex
        self.swing = 50
        self.humanize = 0
    }

    public var cells: Int { max(pulses * subdiv, 1) }

    public static func defaultPattern(pulses: Int, subdiv: Int) -> [AccentLevel] {
        (0..<max(pulses * subdiv, 1)).map { $0 == 0 ? .strong : .normal }
    }

    /// Level of a cell, tolerant of hand-edited files.
    public func level(_ cell: Int) -> AccentLevel {
        cell >= 0 && cell < pattern.count ? pattern[cell] : .normal
    }

    /// Cycle length in beats, given the bar it lives in.
    public func span(bar: Int) -> Fraction { Fraction(fitsBar ? max(bar, 1) : pulses) }

    /// Main pulses per minute at a quarter-note tempo.
    public func pulsesPerMinute(atBPM bpm: Int, bar: Int) -> Double {
        fitsBar ? Double(bpm) * Double(pulses) / Double(max(bar, 1)) : Double(bpm)
    }

    /// Swing only acts on pairs of subdivisions.
    public var swingApplies: Bool { subdiv % 2 == 0 }

    /// Change pulses and subdivision, keeping what was drawn where the cell
    /// still exists.
    public mutating func reshape(pulses newPulses: Int? = nil, subdiv newSubdiv: Int? = nil) {
        let p = min(max(newPulses ?? pulses, Self.pulseRange.lowerBound), Self.pulseRange.upperBound)
        let d = min(max(newSubdiv ?? subdiv, Self.subdivRange.lowerBound), Self.subdivRange.upperBound)
        var out = Self.defaultPattern(pulses: p, subdiv: d)
        for pulse in 0..<min(p, pulses) {
            // The pulse itself always carries over; its subdivisions only if
            // the split did not change.
            out[pulse * d] = level(pulse * subdiv)
            if d == subdiv {
                for k in 1..<max(d, 1) where k < d { out[pulse * d + k] = level(pulse * subdiv + k) }
            }
        }
        pulses = p
        subdiv = d
        pattern = out
    }

    func spec(bar: Int) -> LayerSpec {
        let d = max(subdiv, 1)
        let levels: [AccentSpec] = (0..<cells).map { i in
            switch level(i) {
            case .silent: .silent
            case .strong: .strong
            // A plain subdivision is softer than a plain pulse.
            case .normal: i % d == 0 ? .normal : .ghost
            }
        }
        return LayerSpec(
            name: name, pulses: UInt32(pulses), span: span(bar: bar).spec, subdiv: UInt32(d),
            pattern: levels, sound: UInt8(clamping: sound), subSound: UInt8(clamping: subSound),
            gain: Float(gain), pan: Float(pan), muted: muted,
            swingPermille: UInt16(swingApplies ? min(max(swing, 50), 75) * 10 : 500),
            humanizePermille: UInt16(min(max(humanize, 0), 25) * 10)
        )
    }
}

/// Lowest and highest tempo the app accepts, in whole quarter-note BPM.
public let bpmRange: ClosedRange<Int> = 1...500

public func clampBPM(_ v: Int) -> Int { min(max(v, bpmRange.lowerBound), bpmRange.upperBound) }

/// Tempo of a section. BPM is always a whole number (quarter notes per
/// minute); files written by older versions may hold decimals, which are
/// rounded on load.
public enum TempoModel: Codable, Equatable, Sendable {
    case constant(bpm: Int)
    case ramp(from: Int, to: Int)

    public var startBPM: Int {
        switch self {
        case .constant(let b): b
        case .ramp(let f, _): f
        }
    }

    var spec: TempoSpec {
        func milli(_ b: Int) -> UInt32 { UInt32(clampBPM(b) * 1000) }
        switch self {
        case .constant(let b): return .constant(milliBpm: milli(b))
        case .ramp(let f, let t): return .ramp(fromMilliBpm: milli(f), toMilliBpm: milli(t))
        }
    }

    // Same JSON shape the synthesized conformance used
    // ({"constant":{"bpm":96}} / {"ramp":{"from":80,"to":120}}), but numbers
    // may be fractional or out of range in old or hand-edited files.
    private enum Kind: String, CodingKey { case constant, ramp }
    private enum ConstantKeys: String, CodingKey { case bpm }
    private enum RampKeys: String, CodingKey { case from, to }

    private static func whole(_ d: Double) -> Int {
        guard d.isFinite else { return 120 }
        return clampBPM(Int(min(max(d, -1e6), 1e6).rounded()))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Kind.self)
        if c.contains(.ramp) {
            let r = try c.nestedContainer(keyedBy: RampKeys.self, forKey: .ramp)
            self = .ramp(
                from: Self.whole(try r.decode(Double.self, forKey: .from)),
                to: Self.whole(try r.decode(Double.self, forKey: .to))
            )
        } else {
            let k = try c.nestedContainer(keyedBy: ConstantKeys.self, forKey: .constant)
            self = .constant(bpm: Self.whole(try k.decode(Double.self, forKey: .bpm)))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Kind.self)
        switch self {
        case .constant(let b):
            var k = c.nestedContainer(keyedBy: ConstantKeys.self, forKey: .constant)
            try k.encode(b, forKey: .bpm)
        case .ramp(let f, let t):
            var r = c.nestedContainer(keyedBy: RampKeys.self, forKey: .ramp)
            try r.encode(f, forKey: .from)
            try r.encode(t, forKey: .to)
        }
    }
}

public struct SectionModel: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var tempo: TempoModel
    /// Beats in one bar. The tempo counts these beats.
    public var bar: Int
    public var repeats: Int
    public var layers: [LayerModel]

    public static let barRange = 1...32

    public init(
        name: String = "Section", tempo: TempoModel = .constant(bpm: 120), bar: Int = 4, repeats: Int = 1,
        layers: [LayerModel] = [LayerModel()]
    ) {
        self.name = name
        self.tempo = tempo
        self.bar = bar
        self.repeats = repeats
        self.layers = layers
    }

    /// One repeat lasts until every layer realigns: the least common multiple
    /// of the bar and of every polymeter layer's own cycle.
    public var length: Fraction {
        layers.reduce(Fraction(max(bar, 1))) { Fraction.lcm($0, $1.span(bar: bar)) }
    }

    /// Bars in one repeat.
    public var barsPerRepeat: Int { max(length.num / max(length.den, 1) / max(bar, 1), 1) }

    var spec: SectionSpec {
        SectionSpec(
            name: name, tempo: tempo.spec, length: length.spec,
            repeats: UInt32(max(repeats, 1)), bar: Fraction(max(bar, 1)).spec,
            layers: layers.map { $0.spec(bar: bar) }
        )
    }
}

/// Disappearing click: `play` bars sound, `mute` bars stay silent, repeated.
public struct GapModel: Codable, Equatable, Sendable {
    public var enabled = false
    public var play = 2
    public var mute = 2
    /// Keep the display marking the grid during the silent bars.
    public var showVisual = false

    public static let range = 1...16

    public init() {}
}

public struct ProjectModel: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var sections: [SectionModel]
    public var looping: Bool
    public var gap = GapModel()
    /// Seed of the humanize displacement: the same seed repeats the same feel.
    public var seed: UInt64 = 1

    public init(name: String = "Untitled", sections: [SectionModel], looping: Bool = true) {
        self.name = name
        self.sections = sections
        self.looping = looping
    }

    public var spec: ProgramSpec {
        ProgramSpec(
            sections: sections.map(\.spec), looping: looping,
            gapPlay: gap.enabled ? UInt32(max(gap.play, 1)) : 0,
            gapMute: gap.enabled ? UInt32(max(gap.mute, 1)) : 0,
            seed: seed
        )
    }

    /// 3 against 4 at 96 BPM: the starting point.
    public static var starter: ProjectModel {
        var four = LayerModel(name: "Cuatro", pulses: 4, colorIndex: 0)
        four.pan = -0.25
        var three = LayerModel(name: "Tres", pulses: 3, sound: 2, subSound: 2, colorIndex: 1)
        three.pan = 0.25
        return ProjectModel(
            name: "3 contra 4",
            sections: [SectionModel(name: "Base", tempo: .constant(bpm: 96), layers: [four, three])]
        )
    }
}

public let soundNames = ["High click", "Low click", "Wood", "Cymbal", "Tone", "Rim"]
