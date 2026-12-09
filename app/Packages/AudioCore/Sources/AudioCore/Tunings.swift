import Foundation

public enum Instrument: String, Codable, CaseIterable, Sendable {
    case guitar5, guitar6, guitar7, guitar8, bass4, bass5, bass6

    public var stringCount: Int {
        switch self {
        case .guitar5: 5
        case .bass6: 6
        case .guitar6: 6
        case .guitar7: 7
        case .guitar8: 8
        case .bass4: 4
        case .bass5: 5
        }
    }
}

public struct Tuning: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var instrument: Instrument
    /// MIDI notes, lowest string first.
    public var strings: [Int]
    public var isFactory: Bool

    public init(id: String, name: String, instrument: Instrument, strings: [Int], isFactory: Bool = false) {
        self.id = id; self.name = name; self.instrument = instrument; self.strings = strings; self.isFactory = isFactory
    }

    /// Frequencies of the strings after global transposition.
    /// `stringOffsets` are per-string semitone shifts (index-aligned; missing entries count as 0).
    public func frequencies(a4: Double = 440, semitoneOffset: Int = 0, centsOffset: Double = 0, stringOffsets: [Int] = []) -> [Double] {
        strings.indices.map { i in
            NoteMapper.frequency(midi: strings[i] + semitoneOffset + (stringOffsets.indices.contains(i) ? stringOffsets[i] : 0), a4: a4)
                * pow(2, centsOffset / 1200)
        }
    }

    public static let factory: [Tuning] = {
        func t(_ key: String, _ name: String, _ i: Instrument, _ s: [Int]) -> Tuning {
            Tuning(id: "factory.\(i.rawValue).\(key)", name: name, instrument: i, strings: s, isFactory: true)
        }
        return [
            t("openG", "Open G (GDGBD)", .guitar5, [43, 50, 55, 59, 62]),
            t("adgbe", "ADGBE", .guitar5, [45, 50, 55, 59, 64]),
            t("standard", "Standard (BEADGC)", .bass6, [23, 28, 33, 38, 43, 48]),
            t("dropA", "Drop A (AEADGC)", .bass6, [21, 28, 33, 38, 43, 48]),
            t("standard", "Standard (EADGBE)", .guitar6, [40, 45, 50, 55, 59, 64]),
            t("dropD", "Drop D", .guitar6, [38, 45, 50, 55, 59, 64]),
            t("dropCs", "Drop C#", .guitar6, [37, 44, 49, 54, 58, 63]),
            t("dropC", "Drop C", .guitar6, [36, 43, 48, 53, 57, 62]),
            t("dropB", "Drop B", .guitar6, [35, 42, 47, 52, 56, 61]),
            t("dadgad", "DADGAD", .guitar6, [38, 45, 50, 55, 57, 62]),
            t("openG", "Open G (DGDGBD)", .guitar6, [38, 43, 50, 55, 59, 62]),
            t("openD", "Open D (DADF#AD)", .guitar6, [38, 45, 50, 54, 57, 62]),
            t("openE", "Open E (EBEG#BE)", .guitar6, [40, 47, 52, 56, 59, 64]),
            t("openC", "Open C (CGCGCE)", .guitar6, [36, 43, 48, 55, 60, 64]),
            t("standard", "Standard (BEADGBE)", .guitar7, [35, 40, 45, 50, 55, 59, 64]),
            t("dropA", "Drop A (AEADGBE)", .guitar7, [33, 40, 45, 50, 55, 59, 64]),
            t("aStandard", "A Standard (ADGCFAD)", .guitar7, [33, 38, 43, 48, 53, 57, 62]),
            t("fsStandard", "F# Standard (F#BEADGBE)", .guitar8, [30, 35, 40, 45, 50, 55, 59, 64]),
            t("dropE", "Drop E (EBEADGBE)", .guitar8, [28, 35, 40, 45, 50, 55, 59, 64]),
            t("standard", "Standard (EADG)", .bass4, [28, 33, 38, 43]),
            t("dropD", "Drop D (DADG)", .bass4, [26, 33, 38, 43]),
            t("dStandard", "D Standard (DGCF)", .bass4, [26, 31, 36, 41]),
            t("standard", "Standard (BEADG)", .bass5, [23, 28, 33, 38, 43]),
            t("dropA", "Drop A (AEADG)", .bass5, [21, 28, 33, 38, 43]),
        ]
    }()

    public static func defaultTuning(for instrument: Instrument) -> Tuning {
        factory.first { $0.instrument == instrument }!
    }
}

public enum TuningStoreError: Error { case factoryImmutable, notFound }

/// Custom tunings persisted as JSON; factory tunings are always listed first and are immutable.
public struct TuningStore: Sendable {
    public let url: URL
    public private(set) var custom: [Tuning]

    public init(url: URL? = nil) {
        let resolved = url ?? Self.defaultURL()
        self.url = resolved
        if let data = try? Data(contentsOf: resolved),
           let list = try? JSONDecoder().decode([Tuning].self, from: data) {
            custom = list.map { var t = $0; t.isFactory = false; return t }
        } else {
            custom = []
        }
    }

    public static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: Bundle.main.bundleIdentifier ?? "Tuner", directoryHint: .isDirectory)
            .appending(path: "tunings.json")
    }

    public var all: [Tuning] { Tuning.factory + custom }

    /// Inserts or replaces a custom tuning (matched by id).
    public mutating func save(_ tuning: Tuning) throws {
        guard !Tuning.factory.contains(where: { $0.id == tuning.id }), !tuning.isFactory else {
            throw TuningStoreError.factoryImmutable
        }
        if let i = custom.firstIndex(where: { $0.id == tuning.id }) { custom[i] = tuning } else { custom.append(tuning) }
        try persist()
    }

    public mutating func delete(id: String) throws {
        guard !Tuning.factory.contains(where: { $0.id == id }) else { throw TuningStoreError.factoryImmutable }
        guard custom.contains(where: { $0.id == id }) else { throw TuningStoreError.notFound }
        custom.removeAll { $0.id == id }
        try persist()
    }

    private func persist() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(custom).write(to: url, options: .atomic)
    }
}
