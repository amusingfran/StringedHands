import Foundation
import CoreGraphics

public enum AnnotationKind: String, Codable, CaseIterable, Sendable { case highlight, underline, strikeOut, note }

/// Color con opacidad (a). Componentes en sRGB 0…1.
public struct RGBA: Codable, Equatable, Sendable {
    public var r: Double, g: Double, b: Double, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    public func withOpacity(_ a: Double) -> RGBA { RGBA(r, g, b, min(max(a, 0.05), 1)) }
}

public struct Box: Codable, Equatable, Sendable {
    public var x: Double, y: Double, w: Double, h: Double
    public init(_ r: CGRect) { x = r.minX; y = r.minY; w = r.width; h = r.height }
    public var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

public struct AnnotationRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: AnnotationKind
    public var page: Int
    public var boxes: [Box]
    public var color: RGBA
    public var text: String
    public var created: Date
    public init(id: UUID = UUID(), kind: AnnotationKind, page: Int, boxes: [CGRect], color: RGBA, text: String = "", created: Date = Date()) {
        self.id = id; self.kind = kind; self.page = page; self.boxes = boxes.map(Box.init); self.color = color
        self.text = text; self.created = created
    }
}

// MARK: - Ajustes (color y opacidad por herramienta, recientes), persistidos

public struct AnnotationSettings: Codable, Equatable, Sendable {
    public var colors: [String: RGBA]
    public var recent: [RGBA]
    /// Colores fijados por el usuario (sin opacidad: esa es de cada herramienta).
    public var favorites: [RGBA]
    public static let recentLimit = 8
    public static let favoriteLimit = 16

    public init(colors: [String: RGBA], recent: [RGBA] = [], favorites: [RGBA] = []) {
        self.colors = colors; self.recent = recent; self.favorites = favorites
    }

    // Los ajustes guardados antes de existir los favoritos no tienen esa clave: se leen igual.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        colors = try c.decode([String: RGBA].self, forKey: .colors)
        recent = try c.decodeIfPresent([RGBA].self, forKey: .recent) ?? []
        favorites = try c.decodeIfPresent([RGBA].self, forKey: .favorites) ?? []
    }

    private static func sameHue(_ a: RGBA, _ b: RGBA) -> Bool { abs(a.r - b.r) < 0.01 && abs(a.g - b.g) < 0.01 && abs(a.b - b.b) < 0.01 }
    public func isFavorite(_ c: RGBA) -> Bool { favorites.contains { Self.sameHue($0, c) } }

    /// Añade un favorito (sin duplicar el mismo tono; el más nuevo va primero). false si ya estaba o no cabe.
    @discardableResult
    public mutating func addFavorite(_ c: RGBA) -> Bool {
        guard !isFavorite(c), favorites.count < Self.favoriteLimit else { return false }
        favorites.insert(RGBA(c.r, c.g, c.b, 1), at: 0)
        return true
    }

    public mutating func removeFavorite(_ c: RGBA) { favorites.removeAll { Self.sameHue($0, c) } }

    public static let defaults = AnnotationSettings(colors: [
        AnnotationKind.highlight.rawValue: RGBA(1.0, 0.92, 0.0, 0.5),
        AnnotationKind.underline.rawValue: RGBA(0.1, 0.45, 1.0, 1.0),
        AnnotationKind.strikeOut.rawValue: RGBA(1.0, 0.2, 0.2, 1.0),
        AnnotationKind.note.rawValue: RGBA(1.0, 0.8, 0.0, 1.0),
    ], recent: [])

    public func color(for kind: AnnotationKind) -> RGBA { colors[kind.rawValue] ?? Self.defaults.colors[kind.rawValue]! }

    public mutating func setColor(_ c: RGBA, for kind: AnnotationKind) { colors[kind.rawValue] = c }

    /// Añade a "recientes" sin duplicar el mismo tono (la opacidad no cuenta) y con tope.
    public mutating func pushRecent(_ c: RGBA) {
        recent.removeAll { abs($0.r - c.r) < 0.01 && abs($0.g - c.g) < 0.01 && abs($0.b - c.b) < 0.01 }
        recent.insert(c, at: 0)
        if recent.count > Self.recentLimit { recent.removeLast(recent.count - Self.recentLimit) }
    }
}

public struct AnnotationSettingsStore {
    private let defaults: UserDefaults
    private static let key = "annotationSettings"
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func load() -> AnnotationSettings {
        guard let d = defaults.data(forKey: Self.key), let s = try? JSONDecoder().decode(AnnotationSettings.self, from: d) else { return .defaults }
        return s
    }
    public func save(_ s: AnnotationSettings) { defaults.set(try? JSONEncoder().encode(s), forKey: Self.key) }
}

// MARK: - Almacén por documento (JSON aparte; el PDF original no se toca)

public struct AnnotationStore {
    public private(set) var records: [AnnotationRecord] = []
    private let fileURL: URL

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reader/annotations", isDirectory: true)
    }

    public init(directory: URL = AnnotationStore.defaultDirectory, documentID: String) {
        fileURL = directory.appendingPathComponent("\(documentID).json")
        records = Self.read(fileURL)
    }

    private static func read(_ url: URL) -> [AnnotationRecord] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([AnnotationRecord].self, from: d)) ?? []
    }

    public mutating func reload() { records = Self.read(fileURL) }

    private func save() {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.sortedKeys, .prettyPrinted]
        if let d = try? enc.encode(records) { try? d.write(to: fileURL, options: .atomic) }
    }

    /// Todas las operaciones releen antes de escribir para fusionar con lo que hizo otra ventana.
    public mutating func add(_ r: AnnotationRecord) { reload(); records.removeAll { $0.id == r.id }; records.append(r); save() }
    public mutating func remove(id: UUID) { reload(); records.removeAll { $0.id == id }; save() }
    public mutating func update(id: UUID, _ change: (inout AnnotationRecord) -> Void) {
        reload()
        if let i = records.firstIndex(where: { $0.id == id }) { change(&records[i]); save() }
    }
    public func record(id: UUID) -> AnnotationRecord? { records.first { $0.id == id } }
}
