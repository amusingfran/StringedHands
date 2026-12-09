import Foundation
import PDFKit
import ReaderKit

/// Índice perezoso de etiquetas de ecuación "(1.10)" de un documento: etiqueta -> (página, rect).
/// Se construye una sola vez, en segundo plano y con un PDFDocument PROPIO (PDFKit no es seguro entre hilos),
/// la primera vez que se resuelve una ecuación. Se guarda en ~/Library/Caches/Reader/eqindex/<id>.json y en
/// aperturas posteriores se carga de ahí. En memoria solo queda el diccionario.
public final class EquationIndex: @unchecked Sendable {
    public struct Hit { public let page: Int; public let rect: CGRect; public let strict: Bool }

    private let url: URL, pageCount: Int, documentID: String?
    private let lock = NSLock()
    private var file: EquationIndexFile?
    private var started = false, cancelled = false
    private let done = DispatchSemaphore(value: 0)
    /// Milisegundos de la construcción (0 si se cargó de disco).
    public private(set) var buildMillis: Int = 0
    public private(set) var loadedFromDisk = false
    /// Se llama (en el hilo de fondo) cuando el índice queda listo.
    public var onReady: (() -> Void)?

    static let queue = DispatchQueue(label: "reader.eqindex", qos: .utility)
    private static let tagRE = try! NSRegularExpression(pattern: #"\(\s*\d{1,4}(?:\s*[.\-–—]\s*\d{1,4}){0,2}\s*[a-z]?\s*\)"#)

    public init(url: URL, pageCount: Int, documentID: String?) { self.url = url; self.pageCount = pageCount; self.documentID = documentID }

    public var isReady: Bool { lock.lock(); defer { lock.unlock() }; return file != nil }
    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    /// Espera a que esté listo (herramientas de diagnóstico y pruebas; nunca en el hilo principal de la app).
    @discardableResult public func waitUntilReady(timeout: TimeInterval = 600) -> Bool {
        if isReady { return true }
        if done.wait(timeout: .now() + timeout) == .success { done.signal() }
        return isReady
    }

    public static func cacheFileURL(_ id: String) -> URL? { cacheURL(id) }
    static func cacheURL(_ id: String) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Reader/eqindex/\(id).json")
    }

    /// Arranca (una vez). Si hay caché válida en disco queda listo de inmediato; si no, construye en segundo plano.
    public func start() {
        lock.lock(); if started { lock.unlock(); return }; started = true; lock.unlock()
        if let id = documentID, let u = Self.cacheURL(id), let data = try? Data(contentsOf: u),
           let f = try? JSONDecoder().decode(EquationIndexFile.self, from: data), f.version == EquationIndexFile.currentVersion, f.pageCount == pageCount {
            loadedFromDisk = true
            finish(f); return
        }
        Self.queue.async { [self] in build() }
    }

    private func finish(_ f: EquationIndexFile) {
        lock.lock(); file = f; lock.unlock()
        done.signal()
        onReady?()
    }

    private func build() {
        let t0 = Date()
        var tags: [String: [EquationIndexFile.Entry]] = [:], lenient: [String: [EquationIndexFile.Entry]] = [:]
        // PDFKit retiene el texto y la geometría de cada página que toca: se reabre el documento cada
        // `chunk` páginas para que la memoria quede acotada aunque el libro tenga mil páginas.
        let chunk = 64
        var opened = false
        var start = 0
        while start < pageCount, !isCancelled {
          autoreleasepool {
            guard let doc = PDFDocument(url: url) else { start = pageCount; return }
            opened = true
            let end = min(doc.pageCount, start + chunk)
            guard end > start else { start = pageCount; return }
            for i in start..<end {
                if isCancelled { return }
                autoreleasepool {
                    guard let page = doc.page(at: i), let s = page.string, !s.isEmpty else { return }
                    let ns = s as NSString
                    var pageHits: [(String, EquationIndexFile.Entry, Bool)] = []
                    for m in Self.tagRE.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                        guard let tag = EquationTags.normalize(ns.substring(with: m.range)),
                              let sel = page.selection(for: m.range) else { continue }
                        let b = sel.bounds(for: page)
                        guard !b.isEmpty else { continue }
                        let strict = DestinationResolver.isEquationTag(page, b, labelLength: m.range.length)
                        pageHits.append((tag, .init(page: i, x: b.minX, y: b.minY, w: b.width, h: b.height), strict))
                    }
                    // Orden dentro de la página: de arriba abajo.
                    for (tag, e, strict) in pageHits.sorted(by: { $0.1.y > $1.1.y }) {
                        if strict { tags[tag, default: []].append(e) }
                        else if lenient[tag, default: []].count < 60 { lenient[tag, default: []].append(e) }
                    }
                }
            }
            start = end
          }
        }
        if isCancelled { done.signal(); return }
        guard opened else { finish(EquationIndexFile(pageCount: pageCount, tags: [:], lenient: [:])); return }   // sin guardar: se reintenta en la próxima apertura
        let f = EquationIndexFile(pageCount: pageCount, tags: tags, lenient: lenient)
        buildMillis = Int(Date().timeIntervalSince(t0) * 1000)
        if let id = documentID, let u = Self.cacheURL(id), let data = try? JSONEncoder().encode(f) {
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: u, options: .atomic)
        }
        MemoryRelief.trim()
        finish(f)
    }

    /// Apariciones de la etiqueta (ya normalizada): primero estrictas, luego el resto, en orden de página.
    public func hits(_ tag: String) -> [Hit] {
        lock.lock(); let f = file; lock.unlock()
        guard let f else { return [] }
        func conv(_ es: [EquationIndexFile.Entry]?, _ strict: Bool) -> [Hit] {
            (es ?? []).map { Hit(page: $0.page, rect: CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h), strict: strict) }
        }
        return conv(f.tags[tag], true) + conv(f.lenient?[tag], false)
    }
}
