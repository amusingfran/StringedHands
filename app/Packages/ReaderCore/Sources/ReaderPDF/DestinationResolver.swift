import Foundation
import AppKit
import PDFKit

/// Resolves a reference to its destination by searching the document's text layer, on demand and with an
/// in-memory cache. Equations use a lazy on-disk index (EquationIndex); while it builds,
/// findString is used. No OCR: a scan without text has no destination.
public final class DestinationResolver {
    private let doc: PDFDocument
    private var cache: [String: [Candidate]] = [:]
    private var eqIndex: EquationIndex?
    private var eqStarted = false
    private let fileURL: URL?, documentID: String?
    private lazy var citations = CitationResolver(document: doc, url: fileURL)

    public struct Candidate {
        public let destination: Destination, strict: Bool
        public init(destination: Destination, strict: Bool) { self.destination = destination; self.strict = strict }
    }

    public init(document: PDFDocument, fileURL: URL? = nil, documentID: String? = nil) {
        doc = document; self.fileURL = fileURL; self.documentID = documentID
    }
    deinit { eqIndex?.cancel() }

    /// The document's equation index (nil if there is no file URL). Starts the first time it is asked for.
    public var equationIndex: EquationIndex? {
        if !eqStarted, let u = fileURL {
            eqStarted = true
            let ix = EquationIndex(url: u, pageCount: doc.pageCount, documentID: documentID)
            ix.onReady = { [weak self] in DispatchQueue.main.async { self?.dropEquationCache() } }
            eqIndex = ix
            ix.start()
        }
        return eqIndex
    }

    private func dropEquationCache() { cache = cache.filter { !$0.key.hasPrefix("equation:") } }

    public func resolve(_ ref: Reference) -> Destination? { candidates(ref).first }

    /// Sorted destinations: strict ones (page order), then loose ones (other occurrences of the text); no duplicates, max 20.
    public func candidates(_ ref: Reference) -> [Destination] { detailed(ref).map(\.destination) }

    /// `from`: the citing page. For citations, among candidates of the same group the reference list
    /// following that page is preferred (chapters with their own list), then the earlier ones, nearest first.
    public func detailed(_ ref: Reference, from page: Int? = nil) -> [Candidate] {
        Self.reorder(detailedCached(ref), ref, page)
    }

    /// Non-blocking version for citations (the search goes to a queue with its own document);
    /// `completion` is always called on the main thread. Results cached as in `detailed`.
    public func detailedAsync(_ ref: Reference, from page: Int? = nil, completion: @escaping ([Candidate]) -> Void) {
        // Equations: wait for the index (built in the background) instead of a half search with
        // findString on the main thread; that way a distant equation is never reported as missing.
        if ref.kind == .equation, cache[ref.key] == nil, let ix = equationIndex, !ix.isReady {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                ix.waitUntilReady(timeout: 120)
                DispatchQueue.main.async { guard let self else { return }; completion(self.detailed(ref, from: page)) }
            }
            return
        }
        if ref.kind != .citation || cache[ref.key] != nil { completion(detailed(ref, from: page)); return }
        citations.candidates(key: ref.number) { [weak self] cs in
            guard let self else { return }
            let out = Self.dedupe(cs)
            if self.cache.count >= 256 { self.cache.removeAll() }
            self.cache[ref.key] = out
            completion(Self.reorder(out, ref, page))
        }
    }

    private static func reorder(_ base: [Candidate], _ ref: Reference, _ page: Int?) -> [Candidate] {
        guard ref.kind == .citation, let p = page, base.count > 1 else { return base }
        func order(_ cs: [Candidate]) -> [Candidate] {
            cs.filter { $0.destination.page >= p } + cs.filter { $0.destination.page < p }.reversed()
        }
        return order(base.filter(\.strict)) + order(base.filter { !$0.strict })
    }

    private func detailedCached(_ ref: Reference) -> [Candidate] {
        if let c = cache[ref.key] { return c }
        var useIndex = false
        if ref.kind == .equation, let ix = equationIndex, ix.isReady { useIndex = true }
        let out = Self.dedupe(useIndex ? fromIndex(ref) : compute(ref))
        // A provisional result (index not ready) isn't stored: it is recomputed when ready.
        if ref.kind != .equation || useIndex || fileURL == nil {
            if cache.count >= 256 { cache.removeAll() }
            cache[ref.key] = out
        }
        return out
    }

    private static func dedupe(_ cs: [Candidate]) -> [Candidate] {
        var out: [Candidate] = []
        for c in cs where !out.contains(where: { $0.destination.page == c.destination.page
            && abs($0.destination.rect.minY - c.destination.rect.minY) < 4 && abs($0.destination.rect.minX - c.destination.rect.minX) < 4 }) {
            out.append(c); if out.count == 60 { break }
        }
        return out
    }

    private func fromIndex(_ ref: Reference) -> [Candidate] {
        guard let ix = eqIndex, let tag = EquationTags.normalize("(\(ref.number))") else { return [] }
        var hs = ix.hits(tag)
        if hs.isEmpty { hs = ix.hits(tag + "a") }
        let strict = hs.filter(\.strict), loose = hs.filter { !$0.strict }
        return (strict + loose).compactMap { h in
            guard h.page < doc.pageCount, let page = doc.page(at: h.page) else { return nil }
            return Candidate(destination: Destination(page: h.page, rect: Self.region(.equation, h.rect, page)), strict: h.strict)
        }
    }

    private struct Hit { let page: PDFPage; let bounds: CGRect; let line: String; let lineMinX: CGFloat }

    private func variants(_ ref: Reference) -> [String] {
        let n = ref.number
        switch ref.kind {
        case .equation: return ["(\(n))"] + (n.contains(".") ? ["(\(n.replacingOccurrences(of: ".", with: " ")))"] : [])
        case .figure:   return ["Fig. \(n)", "Figura \(n)", "Figure \(n)", "Fig \(n)"]
        case .section:  return ["Sección \(n)", "Section \(n)", "Sec. \(n)", "§\(n)", "§ \(n)", n]
        case .citation: return []
        case .chapter:  return ["Capítulo \(n)", "Cap. \(n)", "Chapter \(n)", n]
        }
    }

    private func hits(for text: String) -> [Hit] {
        doc.findString(text, withOptions: [.caseInsensitive]).compactMap { sel in
            guard let page = sel.pages.first else { return nil }
            let b = sel.bounds(for: page)
            let cb = page.bounds(for: .cropBox)
            let band = CGRect(x: cb.minX, y: b.midY - 1, width: cb.width, height: 2)
            guard let ls = page.selection(for: band), let s = ls.string else { return nil }
            return Hit(page: page, bounds: b, line: s.trimmingCharacters(in: .whitespaces), lineMinX: ls.bounds(for: page).minX)
        }
    }

    private func order(_ a: Hit, _ b: Hit) -> Bool {
        let ia = doc.index(for: a.page), ib = doc.index(for: b.page)
        return ia != ib ? ia < ib : a.bounds.midY > b.bounds.midY
    }

    /// Text after the number must not continue it ("2.1" is not "2.15" nor "2.1.3").
    private static func endsCleanly(_ rest: Substring) -> Bool {
        guard let c = rest.first else { return true }
        if c.isNumber { return false }
        if c == ".", rest.dropFirst().first?.isNumber == true { return false }
        return true
    }

    private func compute(_ ref: Reference) -> [Candidate] {
        if ref.kind == .citation { return citations.candidates(key: ref.number) }
        let vs = variants(ref)
        var strict: [Hit] = [], lenient: [Hit] = []
        for (i, v) in vs.enumerated() {
            for h in hits(for: v) {
                switch ref.kind {
                case .equation:
                    if Self.isEquationTag(h.page, h.bounds, labelLength: v.count) { strict.append(h) } else { lenient.append(h) }
                case .figure, .section, .chapter, .citation:
                    let isBare = (ref.kind != .figure && i == vs.count - 1)
                    let lower = h.line.lowercased(), vl = v.lowercased()
                    guard lower.hasPrefix(vl), Self.endsCleanly(lower.dropFirst(vl.count)) else { continue }
                    if h.line.contains("....") || h.line.contains(". . .") { continue } // table of contents line
                    let rest = h.line.dropFirst(v.count)
                    if isBare {
                        // "5 Title": requires a separator and a capital letter, short line.
                        guard rest.first == " ", rest.dropFirst().first?.isUppercase == true, h.line.count < 90 else { continue }
                        lenient.append(h)
                    } else if let c = rest.trimmingCharacters(in: .whitespaces).first, ".:–—-".contains(c) || ref.kind != .figure {
                        strict.append(h)
                    } else { lenient.append(h) }
                }
            }
        }
        func cand(_ h: Hit, _ s: Bool) -> Candidate {
            Candidate(destination: Destination(page: doc.index(for: h.page), rect: Self.region(ref.kind, h.bounds, h.page)), strict: s)
        }
        return strict.sorted(by: order).map { cand($0, true) } + lenient.sorted(by: order).map { cand($0, false) }
    }

    /// Is it an equation label rather than a citation in prose? Geometry + adjacent text only (no character
    /// indices, which are unreliable with ligatures): works with two columns. A citation has text attached to the
    /// right or a word/"Eq." to the left; a label doesn't.
    public static func isEquationTag(_ page: PDFPage, _ b: CGRect, labelLength: Int) -> Bool {
        let cb = page.bounds(for: .cropBox)
        func text(x0: CGFloat, x1: CGFloat) -> String {
            guard x1 > x0 else { return "" }
            let band = CGRect(x: x0, y: b.midY - b.height * 0.3, width: x1 - x0, height: b.height * 0.6)
            return (page.selection(for: band)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 1) Texto pegado a la derecha => cita en prosa.
        if !text(x0: b.maxX + 1, x1: min(cb.maxX, b.maxX + 7)).isEmpty { return false }
        // 2) Against the right margin with nothing further right: a label. What is to its left is the
        // formula, which math fonts extract as loose letters that look like prose.
        if b.maxX >= cb.minX + cb.width * 0.78, text(x0: b.maxX + 1, x1: cb.maxX).isEmpty { return true }
        // 3) What precedes it (up to 220 pt, same line).
        let before = text(x0: max(cb.minX, b.minX - 220), x1: b.minX - 1)
        if before.isEmpty { return true }
        return !RefParser.looksLikeProse(before)
    }

    /// Horizontal range to show: the destination's column if the page has two columns (empty central gutter).
    static func columnRange(_ page: PDFPage, _ b: CGRect) -> ClosedRange<CGFloat> {
        let cb = page.bounds(for: .cropBox)
        // Widest empty vertical gutter near the centre (±60 pt, 200 pt tall): if it measures ≥ 6 pt, there are two columns.
        var best: (len: CGFloat, mid: CGFloat)?, runStart: CGFloat?
        var x = cb.midX - 60
        while x <= cb.midX + 60 {
            let strip = CGRect(x: x, y: b.midY - 100, width: 2, height: 200)
            let empty = (page.selection(for: strip)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if empty { runStart = runStart ?? x } else if let r = runStart {
                if best == nil || x - r > best!.len { best = (x - r, (x + r) / 2) }
                runStart = nil
            }
            x += 2
        }
        if let r = runStart, best == nil || x - r > best!.len { best = (x - r, (x + r) / 2) }
        guard let g = best, g.len >= 6 else { return cb.minX...cb.maxX }
        return b.midX <= g.mid ? cb.minX...g.mid : g.mid...cb.maxX
    }

    static func region(_ kind: RefKind, _ b: CGRect, _ page: PDFPage) -> CGRect {
        DestinationGeometry.region(kind, b, page.bounds(for: .cropBox), columnRange(page, b))
    }
}

public enum RegionRenderer {
    /// Draws `rect` (page coords, unrotated) into a bounded in-memory bitmap, upright even if the page has /Rotate.
    public static func image(page: PDFPage, rect: CGRect, maxPixelWidth: CGFloat = 1200, maxScale: CGFloat = 2) -> CGImage? {
        let cb = page.bounds(for: .cropBox)
        let d = PageGeometry.toDisplay(rect, cb: cb, rotation: PageGeometry.rotation(page))
        guard d.width > 0, d.height > 0 else { return nil }
        let s = min(maxScale, maxPixelWidth / d.width)
        let w = Int(ceil(d.width * s)), h = Int(ceil(d.height * s))
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: s, y: s)
        // draw(with: .cropBox) puts the origin of the (already rotated) box at (0,0).
        ctx.translateBy(x: -d.minX, y: -d.minY)
        page.draw(with: .cropBox, to: ctx)
        return ctx.makeImage()
    }

    /// **Vector** crop: a one-page PDF the size of `rect` that draws only that region of the
    /// original page (white background, upright even with /Rotate). Scales without losing sharpness.
    public static func pdfData(page: PDFPage, rect: CGRect) -> Data? {
        let cb = page.bounds(for: .cropBox)
        let d = PageGeometry.toDisplay(rect, cb: cb, rotation: PageGeometry.rotation(page))
        guard d.width > 0, d.height > 0 else { return nil }
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: d.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        ctx.clip(to: box)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(box)
        ctx.translateBy(x: -d.minX, y: -d.minY)
        page.draw(with: .cropBox, to: ctx)
        ctx.endPDFPage(); ctx.closePDF()
        return data as Data
    }

    /// Region to show for an internal link: full width, from 60 pt above the destination point to
    /// 150 pt below (hyperref anchors equations and figures slightly above them). A destination without a
    /// coordinate ("unspecified") is taken as the top of the page.
    public static func linkRegion(_ pt: CGPoint, page: PDFPage) -> CGRect {
        let cb = page.bounds(for: .cropBox)
        let known = pt.y.isFinite && abs(pt.y) < 1e6
        let top = min(cb.maxY, (known ? pt.y : cb.maxY) + 60)
        let bottom = max(cb.minY, top - 210)
        return CGRect(x: cb.minX, y: bottom, width: cb.width, height: max(top - bottom, 20))
    }

    /// Does the page have a text layer? If not (a scan), a vector crop would drag along the whole page image.
    public static func hasTextLayer(_ page: PDFPage) -> Bool {
        (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count >= 20
    }

    /// Crop ready to show: vector if the page has text; for scans, a bitmap at ~3x.
    /// The image size is the region's size in points.
    public static func crop(page: PDFPage, rect: CGRect) -> NSImage? {
        let d = PageGeometry.toDisplay(rect, cb: page.bounds(for: .cropBox), rotation: PageGeometry.rotation(page))
        if hasTextLayer(page), let data = pdfData(page: page, rect: rect), let rep = NSPDFImageRep(data: data) {
            let img = NSImage(size: d.size); img.addRepresentation(rep); return img
        }
        guard let cg = image(page: page, rect: rect, maxPixelWidth: 2400, maxScale: 3) else { return nil }
        return NSImage(cgImage: cg, size: d.size)
    }
}
