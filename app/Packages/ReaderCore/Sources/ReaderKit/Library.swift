import Foundation

// Modelo puro de la biblioteca (sin AppKit/PDFKit): elementos, filtro/orden, recientes, caché de metadatos, OPF y preferencias.

public struct LibraryItem: Codable, Hashable, Sendable {
    public var path: String
    public var documentID: String?
    public var title: String
    public var author: String?
    public var pageCount: Int?
    public var lastPage: Int?
    public var lastOpened: Date?
    public var added: Date
    public var size: Int64
    // Calibre / caché de metadatos (solo para buscar, filtrar y las insignias)
    public var tags: [String]
    public var series: String?
    public var publisher: String?
    public var identifiers: [String]
    public var hasCover: Bool          // hay cover.jpg de Calibre (si no, tarjeta tipográfica)
    public var isScanned: Bool?        // sin capa de texto; nil = desconocido
    public var notesCount: Int?        // notas + pines + anotaciones; nil = desconocido
    /// Clave de búsqueda plegada (minúsculas, sin diacríticos), calculada una vez al crear/actualizar el elemento.
    public private(set) var searchKey: String
    public init(path: String, documentID: String? = nil, title: String, author: String? = nil, pageCount: Int? = nil,
                lastPage: Int? = nil, lastOpened: Date? = nil, added: Date, size: Int64 = 0,
                tags: [String] = [], series: String? = nil, publisher: String? = nil, identifiers: [String] = [],
                hasCover: Bool = false, isScanned: Bool? = nil, notesCount: Int? = nil) {
        self.path = path; self.documentID = documentID; self.title = title; self.author = author
        self.pageCount = pageCount; self.lastPage = lastPage; self.lastOpened = lastOpened; self.added = added; self.size = size
        self.tags = tags; self.series = series; self.publisher = publisher; self.identifiers = identifiers
        self.hasCover = hasCover; self.isScanned = isScanned; self.notesCount = notesCount
        searchKey = ""
        rebuildKey()
    }
    /// Recalcula `searchKey` (llamar tras cambiar título, autor, etiquetas…).
    public mutating func rebuildKey() {
        let name = (path as NSString).lastPathComponent
        let parts = [title, author ?? "", series ?? "", publisher ?? "", name] + tags + identifiers
        searchKey = LibraryText.fold(parts.joined(separator: "\u{1}"))
    }
    /// (lastPage+1)/pageCount acotado a 0…1; nil si falta algún dato.
    public var progress: Double? {
        guard let p = lastPage, let n = pageCount, n > 0 else { return nil }
        return min(1, max(0, Double(p + 1) / Double(n)))
    }
    /// Empezado y sin terminar (para «En curso» y «Seguir leyendo»): pasó de la primera página y no llegó al final.
    public var isInProgress: Bool { (lastPage ?? 0) > 0 && (progress ?? 0) < 1 }
}

public enum LibraryText {
    public static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
}

public enum LibraryFilter: String, CaseIterable, Codable, Sendable {
    case all, inProgress, withNotes, scanned
    public var title: String {
        switch self {
        case .all: return L("lib.filter.all")
        case .inProgress: return L("lib.filter.inProgress")
        case .withNotes: return L("lib.filter.withNotes")
        case .scanned: return L("lib.filter.scanned")
        }
    }
    public func matches(_ it: LibraryItem) -> Bool {
        switch self {
        case .all: return true
        case .inProgress: return it.isInProgress
        case .withNotes: return (it.notesCount ?? 0) > 0
        case .scanned: return it.isScanned == true
        }
    }
}

public enum LibrarySort: String, CaseIterable, Codable, Sendable {
    case recent, title, author, progress, added
    public var title: String {
        switch self {
        case .recent: return L("sort.recent")
        case .title: return L("sort.title")
        case .author: return L("sort.author")
        case .progress: return L("sort.progress")
        case .added: return L("sort.added")
        }
    }
}

public enum LibrarySource: String, Codable, Sendable { case recents, folder }
public enum LibraryViewMode: String, Codable, Sendable { case grid, list }

public struct LibraryQuery {
    public var text: String
    public var sort: LibrarySort
    public var filter: LibraryFilter
    public init(text: String = "", sort: LibrarySort = .recent, filter: LibraryFilter = .all) { self.text = text; self.sort = sort; self.filter = filter }

    /// Cada palabra de la búsqueda debe aparecer (sin mayúsculas ni diacríticos) en título, autores, serie, etiquetas,
    /// editorial, identificadores o nombre de archivo: se compara con la clave ya plegada de cada elemento.
    public func apply(_ items: [LibraryItem]) -> [LibraryItem] {
        let words = LibraryText.fold(text).split(whereSeparator: \.isWhitespace).map(String.init)
        let filtered = (words.isEmpty && filter == .all) ? items : items.filter { it in
            filter.matches(it) && words.allSatisfy { it.searchKey.contains($0) }
        }
        func byTitle(_ a: LibraryItem, _ b: LibraryItem) -> ComparisonResult { a.title.localizedStandardCompare(b.title) }
        return filtered.enumerated().sorted { l, r in
            let a = l.element, b = r.element
            var c: ComparisonResult = .orderedSame
            switch sort {
            case .recent:
                switch (a.lastOpened, b.lastOpened) {
                case let (x?, y?): c = x == y ? .orderedSame : (x > y ? .orderedAscending : .orderedDescending)
                case (_?, nil): c = .orderedAscending
                case (nil, _?): c = .orderedDescending
                default: break
                }
            case .title: c = byTitle(a, b)
            case .author:
                switch (a.author, b.author) {
                case let (x?, y?): c = x.localizedStandardCompare(y)
                case (_?, nil): c = .orderedAscending
                case (nil, _?): c = .orderedDescending
                default: break
                }
            case .progress:
                let x = a.progress ?? -1, y = b.progress ?? -1
                c = x == y ? .orderedSame : (x > y ? .orderedAscending : .orderedDescending)
            case .added:
                c = a.added == b.added ? .orderedSame : (a.added > b.added ? .orderedAscending : .orderedDescending)
            }
            if c == .orderedSame && sort != .title { c = byTitle(a, b) }
            if c == .orderedSame { return l.offset < r.offset }
            return c == .orderedAscending
        }.map(\.element)
    }
}

// MARK: Recientes

public struct RecentEntry: Codable, Equatable, Sendable {
    public var path: String
    public var documentID: String
    public var lastOpened: Date
    public init(path: String, documentID: String, lastOpened: Date) {
        self.path = path; self.documentID = documentID; self.lastOpened = lastOpened
    }
}

public struct RecentsStore {
    public static let maxItems = 50
    private let url: URL
    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reader/library", isDirectory: true)
    }
    public init(directory: URL = RecentsStore.defaultDirectory) { url = directory.appendingPathComponent("recents.json") }

    private struct File: Codable { var version: Int; var items: [RecentEntry] }
    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
    private static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }

    public func load() -> [RecentEntry] {
        guard let d = try? Data(contentsOf: url), let f = try? Self.decoder.decode(File.self, from: d) else { return [] }
        return f.items
    }
    private func write(_ items: [RecentEntry]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? Self.encoder.encode(File(version: 1, items: Array(items.prefix(Self.maxItems)))) { try? d.write(to: url, options: .atomic) }
    }
    public func record(path: String, documentID: String, date: Date = Date()) {
        var items = load().filter { $0.documentID != documentID }
        items.insert(RecentEntry(path: path, documentID: documentID, lastOpened: date), at: 0)
        write(items)
    }
    public func remove(documentID: String) {
        let items = load()
        let kept = items.filter { $0.documentID != documentID }
        if kept.count != items.count { write(kept) }
    }
    public func prune(keepingIf exists: (String) -> Bool) {
        let items = load()
        let kept = items.filter { exists($0.path) }
        if kept.count != items.count { write(kept) }
    }
}

// MARK: Caché de metadatos

public struct MetadataCache {
    public struct Entry: Codable, Equatable, Sendable {
        public var size: Int64
        public var mtime: Double
        public var documentID: String?
        public var title: String?
        public var author: String?
        public var pageCount: Int?
        // v2: lo que buscan y muestran la biblioteca (no se guarda la descripción del OPF)
        public var schema: Int?
        public var tags: [String]?
        public var series: String?
        public var publisher: String?
        public var identifiers: [String]?
        public var hasCover: Bool?
        public var scanned: Bool?
        public var notes: Int?          // notas + pines + anotaciones
        public var notesStamp: Double?  // marca de los JSON de notas cuando se contó (si cambia, se vuelve a contar)
        public init(size: Int64, mtime: Double, documentID: String? = nil, title: String? = nil, author: String? = nil, pageCount: Int? = nil,
                    tags: [String]? = nil, series: String? = nil, publisher: String? = nil, identifiers: [String]? = nil,
                    hasCover: Bool? = nil, scanned: Bool? = nil) {
            self.size = size; self.mtime = mtime; self.documentID = documentID; self.title = title; self.author = author; self.pageCount = pageCount
            schema = MetadataCache.schema
            self.tags = tags; self.series = series; self.publisher = publisher; self.identifiers = identifiers
            self.hasCover = hasCover; self.scanned = scanned
        }
    }
    public static let schema = 2
    public static let maxEntries = 10_000
    private struct File: Codable { var version: Int; var order: [String]; var entries: [String: Entry] }

    private let url: URL
    private var loaded = false
    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var dirty = false

    public static var defaultURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Reader/library/meta.json")
    }
    public init(url: URL = MetadataCache.defaultURL) { self.url = url }

    // Una sola copia por sesión de la biblioteca: meta.json se decodifica una vez (no en cada recarga) y se suelta al dejar de verse.
    private static let sharedLock = NSLock()
    nonisolated(unsafe) private static var shared: MetadataCache?
    public static func withShared<T>(_ body: (inout MetadataCache) -> T) -> T {
        sharedLock.lock(); defer { sharedLock.unlock() }
        var c = shared ?? MetadataCache()
        shared = nil                       // la copia vive solo en `c` mientras se usa (evita copiar al mutar)
        defer { shared = c }
        return body(&c)
    }
    /// Guarda lo pendiente y suelta la copia compartida.
    public static func releaseShared() {
        sharedLock.lock(); defer { sharedLock.unlock() }
        shared?.save(); shared = nil
    }

    private mutating func ensureLoaded() {
        guard !loaded else { return }
        loaded = true
        guard let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(File.self, from: d) else { return }
        entries = f.entries
        order = f.order.filter { f.entries[$0] != nil }
    }
    /// Entrada vigente (mismo tamaño y fecha, y del esquema actual); nil si hay que volver a leer el PDF.
    public mutating func entry(path: String, size: Int64, mtime: Double) -> Entry? {
        ensureLoaded()
        guard let e = entries[path], e.size == size, e.mtime == mtime, e.schema == Self.schema else { return nil }
        return e
    }
    public mutating func set(_ e: Entry, path: String) {
        ensureLoaded()
        if entries[path] == nil { order.append(path) }
        entries[path] = e; dirty = true
        if order.count > Self.maxEntries {
            let drop = order.count - Self.maxEntries
            for p in order.prefix(drop) { entries[p] = nil }
            order.removeFirst(drop)
        }
    }
    public var count: Int { entries.count }
    /// Escribe solo si hubo cambios.
    public mutating func save() {
        guard loaded, dirty else { return }
        dirty = false
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(File(version: 1, order: order, entries: entries)) { try? d.write(to: url, options: .atomic) }
    }
}

// MARK: OPF (Calibre)

public struct OPFMetadata: Equatable, Sendable {
    public var title: String?, author: String?, publisher: String?, series: String?
    public var tags: [String] = [], identifiers: [String] = []
    public init() {}
}

public enum OPFParser {
    public static func parse(_ data: Data) -> (title: String?, author: String?) {
        let m = parseFull(data); return (m.title, m.author)
    }
    /// Título, autor, editorial, serie, etiquetas (`dc:subject`) e identificadores (ISBN, DOI…; sin el UUID de Calibre).
    /// La descripción no se lee ni se guarda.
    public static func parseFull(_ data: Data) -> OPFMetadata {
        let h = Handler()
        let p = XMLParser(data: data)
        p.delegate = h
        p.shouldResolveExternalEntities = false
        p.parse()
        func clean(_ s: String?) -> String? { let t = s?.trimmingCharacters(in: .whitespacesAndNewlines); return (t?.isEmpty ?? true) ? nil : String(t!.prefix(300)) }
        var m = OPFMetadata()
        m.title = clean(h.title); m.author = clean(h.author); m.publisher = clean(h.publisher); m.series = clean(h.series)
        m.tags = Array(h.tags.compactMap(clean).prefix(40)); m.identifiers = Array(h.identifiers.compactMap(clean).prefix(10))
        return m
    }
    private final class Handler: NSObject, XMLParserDelegate {
        var title: String?, author: String?, publisher: String?, series: String?
        var tags: [String] = [], identifiers: [String] = []
        private var current: String?, buf = "", scheme = ""
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            let n = name.lowercased()
            if n == "dc:title" || n == "title" { if title == nil { current = "t"; buf = "" } }
            else if n == "dc:creator" || n == "creator" { if author == nil { current = "a"; buf = "" } }
            else if n.hasSuffix("publisher") { if publisher == nil { current = "p"; buf = "" } }
            else if n.hasSuffix("subject") { current = "s"; buf = "" }
            else if n.hasSuffix("identifier") { current = "i"; buf = ""; scheme = (attributes["opf:scheme"] ?? attributes["scheme"] ?? "").lowercased() }
            else if n == "meta", attributes["name"] == "calibre:series", series == nil { series = attributes["content"] }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if current != nil { buf += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard let c = current else { return }
            let n = name.lowercased()
            if c == "t", n.hasSuffix("title") { title = buf; current = nil }
            else if c == "a", n.hasSuffix("creator") { author = buf; current = nil }
            else if c == "p", n.hasSuffix("publisher") { publisher = buf; current = nil }
            else if c == "s", n.hasSuffix("subject") { tags.append(buf); current = nil }
            else if c == "i", n.hasSuffix("identifier") {
                if scheme != "calibre" && scheme != "uuid" { identifiers.append(buf) }
                current = nil
            }
        }
    }
}

// MARK: Preferencias

public struct LibraryPreferences {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public var folder: String? {
        get { defaults.string(forKey: "libraryFolder") }
        nonmutating set { if let v = newValue { defaults.set(v, forKey: "libraryFolder") } else { defaults.removeObject(forKey: "libraryFolder") } }
    }
    public var source: LibrarySource {
        get { defaults.string(forKey: "librarySource").flatMap(LibrarySource.init(rawValue:)) ?? .recents }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "librarySource") }
    }
    public var viewMode: LibraryViewMode {
        get { defaults.string(forKey: "libraryView").flatMap(LibraryViewMode.init(rawValue:)) ?? .grid }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "libraryView") }
    }
    public var sort: LibrarySort {
        get { defaults.string(forKey: "librarySort").flatMap(LibrarySort.init(rawValue:)) ?? .recent }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "librarySort") }
    }
}
