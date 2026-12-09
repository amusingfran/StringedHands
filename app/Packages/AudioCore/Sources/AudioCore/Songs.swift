import Foundation

/// A saved per-song tuning setup.
public struct Song: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var artist: String?
    public var tuningID: String
    public var semitoneOffset: Int
    public var centsOffset: Double
    /// Optional A4 override; nil keeps the current reference.
    public var a4: Double?

    public init(id: String = UUID().uuidString, title: String, artist: String? = nil, tuningID: String,
                semitoneOffset: Int = 0, centsOffset: Double = 0, a4: Double? = nil) {
        self.id = id; self.title = title; self.artist = artist; self.tuningID = tuningID
        self.semitoneOffset = semitoneOffset; self.centsOffset = centsOffset; self.a4 = a4
    }

    public func matches(query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return title.localizedStandardContains(q) || (artist?.localizedStandardContains(q) ?? false)
    }
}

/// Songs persisted as JSON (ordered; the order is the user's).
public struct SongStore: Sendable {
    public let url: URL
    public private(set) var songs: [Song]

    public init(url: URL? = nil) {
        let resolved = url ?? Self.defaultURL()
        self.url = resolved
        if let data = try? Data(contentsOf: resolved), let list = try? JSONDecoder().decode([Song].self, from: data) {
            songs = list
        } else {
            songs = []
        }
    }

    public static func defaultURL() -> URL {
        TuningStore.defaultURL().deletingLastPathComponent().appending(path: "songs.json")
    }

    /// Inserts (at the end) or replaces a song, matched by id.
    public mutating func save(_ song: Song) throws {
        if let i = songs.firstIndex(where: { $0.id == song.id }) { songs[i] = song } else { songs.append(song) }
        try persist()
    }

    public mutating func delete(id: String) throws {
        songs.removeAll { $0.id == id }
        try persist()
    }

    public mutating func move(from: IndexSet, to: Int) throws {
        let moving = from.sorted().map { songs[$0] }
        let before = from.filter { $0 < to }.count
        for i in from.sorted().reversed() { songs.remove(at: i) }
        songs.insert(contentsOf: moving, at: to - before)
        try persist()
    }

    /// Adds songs whose id is not present yet; returns how many were added.
    @discardableResult
    public mutating func merge(_ incoming: [Song]) throws -> Int {
        var added = 0
        for s in incoming where !songs.contains(where: { $0.id == s.id }) { songs.append(s); added += 1 }
        if added > 0 { try persist() }
        return added
    }

    private func persist() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(songs).write(to: url, options: .atomic)
    }
}

/// A preference value in the export file.
public enum PrefValue: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool)

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else { self = .string(try c.decode(String.self)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        }
    }

    public init?(any value: Any?) {
        switch value {
        case let b as Bool where type(of: value!) == Bool.self: self = .bool(b)
        case let s as String: self = .string(s)
        case let n as NSNumber:
            self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
        default: return nil
        }
    }

    public var anyValue: Any {
        switch self { case .string(let s): s; case .number(let n): n; case .bool(let b): b }
    }
}

/// Everything the user can move between devices: custom tunings, songs and preferences.
public struct Backup: Codable, Equatable, Sendable {
    public static let format = "afinador-backup"
    public var format: String = Backup.format
    public var version = 1
    public var exportedAt: Date
    public var customTunings: [Tuning]
    public var songs: [Song]
    public var preferences: [String: PrefValue]

    public init(exportedAt: Date = Date(), customTunings: [Tuning], songs: [Song], preferences: [String: PrefValue]) {
        self.exportedAt = exportedAt; self.customTunings = customTunings; self.songs = songs; self.preferences = preferences
    }

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(self)
    }

    public static func decode(_ data: Data) throws -> Backup {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let b = try dec.decode(Backup.self, from: data)
        guard b.format == Backup.format else { throw BackupError.notABackup }
        return b
    }
}

public enum BackupError: Error { case notABackup }

public struct ImportSummary: Equatable, Sendable {
    public var tuningsAdded = 0, songsAdded = 0, preferencesApplied = 0
    public init() {}
}
