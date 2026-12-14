import Foundation
import CoreGraphics

// MARK: - Pines (recortes permanentes por libro)

public struct Pin: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var page: Int            // 0-based
    public var rect: Box            // page space
    public var caption: String?
    public var created: Date
    public init(id: String = UUID().uuidString, page: Int, rect: CGRect, caption: String? = nil, created: Date = Date()) {
        self.id = id; self.page = page; self.rect = Box(rect); self.caption = caption
        self.created = Date(timeIntervalSince1970: created.timeIntervalSince1970.rounded(.down))    // ISO 8601 guarda segundos enteros
    }
}

enum NotesFile {
    static func appSupport(_ sub: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reader/\(sub)", isDirectory: true)
    }
    static func encoder() -> JSONEncoder {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys, .prettyPrinted]; return e
    }
    static func decoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
    static func write<T: Encodable>(_ v: T, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? encoder().encode(v) { try? d.write(to: url, options: .atomic) }
    }
}

/// `pins/<documentID>.json` = `{"version":1,"pins":[…]}`. The array order is the panel order.
/// Every operation re-reads before writing, to merge with what another window did.
public struct PinStore {
    private struct File: Codable { var version = 1; var pins: [Pin] }
    public private(set) var pins: [Pin] = []
    private let fileURL: URL

    public static var defaultDirectory: URL { NotesFile.appSupport("pins") }

    public init(directory: URL = PinStore.defaultDirectory, documentID: String) {
        fileURL = directory.appendingPathComponent("\(documentID).json")
        pins = Self.read(fileURL)
    }

    private static func read(_ url: URL) -> [Pin] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? NotesFile.decoder().decode(File.self, from: d))?.pins ?? []
    }
    private func save() { NotesFile.write(File(pins: pins), to: fileURL) }

    public mutating func load() { pins = Self.read(fileURL) }

    public mutating func add(_ p: Pin) { load(); pins.removeAll { $0.id == p.id }; pins.append(p); save() }
    public mutating func remove(id: String) { load(); pins.removeAll { $0.id == id }; save() }
    /// Empty or whitespace-only title = untitled.
    public mutating func rename(id: String, caption: String?) {
        load()
        guard let i = pins.firstIndex(where: { $0.id == id }) else { return }
        let t = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        pins[i].caption = (t?.isEmpty ?? true) ? nil : t
        save()
    }
    /// Moves the pin from position `from` to position `to` (final index in the resulting array).
    public mutating func move(from: Int, to: Int) {
        load()
        guard pins.indices.contains(from), to >= 0, to < pins.count else { return }
        pins.insert(pins.remove(at: from), at: to)
        save()
    }
    public func pin(id: String) -> Pin? { pins.first { $0.id == id } }
}

// MARK: - Notas por libro

public struct DocumentNotes: Codable, Equatable, Sendable {
    public var version = 1
    public var summary: String = ""
    public var comments: [String: String] = [:]
    public init(summary: String = "", comments: [String: String] = [:]) { self.summary = summary; self.comments = comments }
}

/// `notes/<documentID>.json`: the free summary (Markdown) and one comment per annotation id.
public struct NotesStore {
    public private(set) var notes = DocumentNotes()
    private let fileURL: URL

    public static var defaultDirectory: URL { NotesFile.appSupport("notes") }

    public init(directory: URL = NotesStore.defaultDirectory, documentID: String) {
        fileURL = directory.appendingPathComponent("\(documentID).json")
        notes = Self.read(fileURL)
    }

    private static func read(_ url: URL) -> DocumentNotes {
        guard let d = try? Data(contentsOf: url) else { return DocumentNotes() }
        return (try? NotesFile.decoder().decode(DocumentNotes.self, from: d)) ?? DocumentNotes()
    }
    private func save() { NotesFile.write(notes, to: fileURL) }

    public mutating func load() { notes = Self.read(fileURL) }
    public mutating func setSummary(_ s: String) { load(); notes.summary = s; save() }
    /// Empty (or whitespace-only) text deletes the comment.
    public mutating func setComment(id: String, text: String) {
        load()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { notes.comments[id] = nil } else { notes.comments[id] = text }
        save()
    }
    /// Appends `text` to the end of the summary, separated by a blank line.
    public mutating func appendToSummary(_ text: String) {
        load()
        let s = notes.summary
        notes.summary = s.isEmpty ? text : s.trimmingCharacters(in: .newlines) + "\n\n" + text
        save()
    }
}

// MARK: - Pin syntax inside the summary and ordering helpers

public enum NotesSyntax {
    public static func pinLine(_ id: String) -> String { "![pin](pin:\(id))" }
    /// If the line is exactly `![pin](pin:<id>)`, returns the id.
    public static func pinID(inLine line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("![pin](pin:"), t.hasSuffix(")") else { return nil }
        let id = String(t.dropFirst("![pin](pin:".count).dropLast())
        return id.isEmpty || id.contains(")") || id.contains(" ") ? nil : id
    }
    /// Quote: `> text` and `> — [p. N](link)`.
    public static func quote(text: String, page: Int, link: String, bundle: Bundle? = nil) -> String {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines)
            .map { "> " + $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        return body + "\n> — [\(L("md.page", page + 1, bundle: bundle))](\(link))"
    }
    /// Reading order: page, and within it, top to bottom.
    public static func readingOrder(_ a: AnnotationRecord, _ b: AnnotationRecord) -> Bool {
        (a.page, -topY(a)) < (b.page, -topY(b))
    }
    public static func topY(_ r: AnnotationRecord) -> Double { r.boxes.map { $0.y + $0.h }.max() ?? 0 }
    public static func union(_ r: AnnotationRecord) -> CGRect? {
        let u = r.boxes.map(\.rect).reduce(CGRect.null) { $0.union($1) }
        return u.isNull ? nil : u
    }
}

public enum NotesMarkdown {
    public static func export(title: String, fileURL: String, summary: String, annotations: [AnnotationRecord],
                              comments: [String: String], pins: [Pin], bundle: Bundle? = nil, snippet: (AnnotationRecord) -> String = { $0.text }) -> String {
        func link(_ page: Int, _ r: CGRect?) -> String {
            DeepLink.make(path: fileURL, page: page, x: Double(r?.minX ?? 0), y: Double(r?.maxY ?? 0))?.absoluteString ?? ""
        }
        var out = "# \(title)\n\n"
        let pinByID = Dictionary(pins.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let s = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty {
            // A `![pin](pin:id)` line doesn't exist outside the app: it becomes a link to the pin.
            let lines = s.components(separatedBy: "\n").map { line -> String in
                guard let id = NotesSyntax.pinID(inLine: line), let p = pinByID[id] else { return line }
                return "[\(p.caption ?? L("md.pin", bundle: bundle)) · \(L("md.page", p.page + 1, bundle: bundle))](\(link(p.page, p.rect.rect)))"
            }
            out += lines.joined(separator: "\n") + "\n\n"
        }
        let sorted = annotations.sorted(by: NotesSyntax.readingOrder)
        if !sorted.isEmpty {
            out += "## \(L("md.annotations", bundle: bundle))\n\n"
            for r in sorted {
                let u = NotesSyntax.union(r)
                let quote = snippet(r).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                out += "- **\(AnnotationMarkdown.colorName(r.color, bundle: bundle))** · [\(L("md.page", r.page + 1, bundle: bundle))](\(link(r.page, u)))"
                if !quote.isEmpty { out += "\n  > \(quote)" }
                if let c = comments[r.id.uuidString], !c.isEmpty {
                    out += "\n\n" + c.components(separatedBy: "\n").map { "  " + $0 }.joined(separator: "\n")
                }
                out += "\n\n"
            }
        }
        if !pins.isEmpty {
            out += "## \(L("md.pins", bundle: bundle))\n\n"
            for p in pins { out += "- [\(p.caption ?? L("md.pin", bundle: bundle)) · \(L("md.page", p.page + 1, bundle: bundle))](\(link(p.page, p.rect.rect)))\n" }
            out += "\n"
        }
        return out
    }
}
