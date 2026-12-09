import Foundation
import CryptoKit

/// Identificador estable de un PDF por contenido (no por ruta): tamaño + primeros y últimos 64 KB.
public enum DocumentID {
    public static func hash(of url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let size = try? fh.seekToEnd() else { return nil }
        let chunk = UInt64(65_536)
        var h = SHA256()
        h.update(data: Data("\(size)".utf8))
        try? fh.seek(toOffset: 0)
        if let head = try? fh.read(upToCount: Int(chunk)) { h.update(data: head) }
        if size > chunk {
            try? fh.seek(toOffset: max(chunk, size - chunk))
            if let tail = try? fh.read(upToCount: Int(chunk)) { h.update(data: tail) }
        }
        return h.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// Marcas tipo dedo (a–z, A–Z) persistidas en un JSON por documento, fuera del PDF.
public struct MarkStore {
    public private(set) var marks: [String: Location] = [:]
    private let fileURL: URL

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reader/marks", isDirectory: true)
    }

    public init(directory: URL = MarkStore.defaultDirectory, documentID: String) {
        fileURL = directory.appendingPathComponent("\(documentID).json")
        marks = Self.read(fileURL)
    }

    public static func isValidKey(_ s: String) -> Bool {
        s.count == 1 && s.unicodeScalars.allSatisfy { ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122) }
    }

    public subscript(key: String) -> Location? { marks[key] }

    /// Relee el JSON: otra ventana con el mismo PDF puede haber añadido marcas.
    public mutating func refresh() { marks = Self.read(fileURL) }

    private static func read(_ url: URL) -> [String: Location] {
        guard let data = try? Data(contentsOf: url),
              let m = try? JSONDecoder().decode([String: Location].self, from: data) else { return [:] }
        return m
    }

    @discardableResult
    public mutating func set(_ key: String, _ loc: Location) -> Bool {
        guard Self.isValidKey(key) else { return false }
        refresh()                      // fusiona con lo que escribieron otras ventanas
        marks[key] = loc
        return save()
    }

    @discardableResult
    private func save() -> Bool {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys, .prettyPrinted]
            try enc.encode(marks).write(to: fileURL, options: .atomic)
            return true
        } catch { return false }
    }
}
