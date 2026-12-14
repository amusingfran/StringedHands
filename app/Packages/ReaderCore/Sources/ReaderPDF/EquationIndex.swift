import Foundation
import PDFKit
import ReaderKit

/// Lazy index of a document's equation labels "(1.10)": label -> (page, rect).
/// Built only once, in the background, with its OWN PDFDocument (PDFKit isn't thread-safe),
/// the first time an equation is resolved. Saved in ~/Library/Caches/Reader/eqindex/<id>.json, and
/// later openings load it from there. Only the dictionary stays in memory.
public final class EquationIndex: @unchecked Sendable {
    public struct Hit { public let page: Int; public let rect: CGRect; public let strict: Bool }

    private let url: URL, pageCount: Int, documentID: String?
    private let lock = NSLock()
    private var file: EquationIndexFile?
    private var started = false, cancelled = false
    private let done = DispatchSemaphore(value: 0)
    /// Milliseconds the build took (0 if loaded from disk).
    public private(set) var buildMillis: Int = 0
    public private(set) var loadedFromDisk = false
    /// Called (on the background thread) when the index is ready.
    public var onReady: (() -> Void)?

    static let queue = DispatchQueue(label: "reader.eqindex", qos: .utility)
    private static let tagRE = try! NSRegularExpression(pattern: #"\(\s*\d{1,4}(?:\s*[.\-–—]\s*\d{1,4}){0,2}\s*[a-z]?\s*\)"#)

    public init(url: URL, pageCount: Int, documentID: String?) { self.url = url; self.pageCount = pageCount; self.documentID = documentID }

    public var isReady: Bool { lock.lock(); defer { lock.unlock() }; return file != nil }
    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    /// Waits until ready (diagnostic tools and tests; never on the app's main thread).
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

    /// Starts (once). With a valid disk cache it is ready immediately; otherwise it builds in the background.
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
        // PDFKit keeps the text and geometry of every page it touches: the document is reopened every
        // `chunk` pages so memory stays bounded even if the book has a thousand pages.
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
                    // Order within the page: top to bottom.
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
        guard opened else { finish(EquationIndexFile(pageCount: pageCount, tags: [:], lenient: [:])); return }   // not saved: retried on the next opening
        let f = EquationIndexFile(pageCount: pageCount, tags: tags, lenient: lenient)
        buildMillis = Int(Date().timeIntervalSince(t0) * 1000)
        if let id = documentID, let u = Self.cacheURL(id), let data = try? JSONEncoder().encode(f) {
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: u, options: .atomic)
        }
        MemoryRelief.trim()
        finish(f)
    }

    /// Occurrences of the (already normalised) label: strict ones first, then the rest, in page order.
    public func hits(_ tag: String) -> [Hit] {
        lock.lock(); let f = file; lock.unlock()
        guard let f else { return [] }
        func conv(_ es: [EquationIndexFile.Entry]?, _ strict: Bool) -> [Hit] {
            (es ?? []).map { Hit(page: $0.page, rect: CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h), strict: strict) }
        }
        return conv(f.tags[tag], true) + conv(f.lenient?[tag], false)
    }
}
