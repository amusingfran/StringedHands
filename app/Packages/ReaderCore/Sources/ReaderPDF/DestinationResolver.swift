import Foundation
import AppKit
import PDFKit

/// Resuelve una referencia a su destino buscando en la capa de texto del documento, bajo demanda y con
/// caché en memoria. Las ecuaciones usan un índice perezoso en disco (EquationIndex); mientras se construye,
/// se busca con findString. Sin OCR: en un escaneado sin texto no hay destino.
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

    /// Índice de ecuaciones del documento (nil si no hay URL de archivo). Arranca la primera vez que se pide.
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

    /// Destinos ordenados: estrictos (orden de página) y luego los laxos (otras apariciones del texto); sin duplicados, máx. 20.
    public func candidates(_ ref: Reference) -> [Destination] { detailed(ref).map(\.destination) }

    /// `from`: página que cita. Para citas, entre los candidatos del mismo grupo se prefiere la lista de
    /// referencias que sigue a esa página (capítulos con su propia lista) y luego las anteriores, de la más cercana.
    public func detailed(_ ref: Reference, from page: Int? = nil) -> [Candidate] {
        Self.reorder(detailedCached(ref), ref, page)
    }

    /// Versión sin bloquear el hilo principal para citas (la búsqueda va a una cola con su propio documento);
    /// `completion` se llama siempre en el principal. Resultados cacheados como en `detailed`.
    public func detailedAsync(_ ref: Reference, from page: Int? = nil, completion: @escaping ([Candidate]) -> Void) {
        // Ecuaciones: se espera al índice (se construye en segundo plano) en vez de buscar a medias con
        // findString en el hilo principal; así nunca se da por inexistente una ecuación lejana.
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
        // Un resultado provisional (sin índice listo) no se guarda: al estar listo se recalcula.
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

    /// Texto tras el número no debe continuarlo ("2.1" no es "2.15" ni "2.1.3").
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
                    if h.line.contains("....") || h.line.contains(". . .") { continue } // línea de índice general
                    let rest = h.line.dropFirst(v.count)
                    if isBare {
                        // "5 Título": exige separador y mayúscula, línea corta.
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

    /// ¿Es una etiqueta de ecuación y no una cita en prosa? Solo geometría + texto adyacente (sin índices de
    /// carácter, que no son fiables con ligaduras): vale a dos columnas. Una cita lleva texto pegado a la
    /// derecha o una palabra/"Eq." a la izquierda; la etiqueta, no.
    public static func isEquationTag(_ page: PDFPage, _ b: CGRect, labelLength: Int) -> Bool {
        let cb = page.bounds(for: .cropBox)
        func text(x0: CGFloat, x1: CGFloat) -> String {
            guard x1 > x0 else { return "" }
            let band = CGRect(x: x0, y: b.midY - b.height * 0.3, width: x1 - x0, height: b.height * 0.6)
            return (page.selection(for: band)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 1) Texto pegado a la derecha => cita en prosa.
        if !text(x0: b.maxX + 1, x1: min(cb.maxX, b.maxX + 7)).isEmpty { return false }
        // 2) Pegada al margen derecho y nada más a la derecha: etiqueta. Lo que tiene a la izquierda es la
        //    fórmula, que con fuentes matemáticas se extrae como letras sueltas y parece prosa.
        if b.maxX >= cb.minX + cb.width * 0.78, text(x0: b.maxX + 1, x1: cb.maxX).isEmpty { return true }
        // 3) Lo que precede (hasta 220 pt, misma línea).
        let before = text(x0: max(cb.minX, b.minX - 220), x1: b.minX - 1)
        if before.isEmpty { return true }
        return !RefParser.looksLikeProse(before)
    }

    /// Rango horizontal a mostrar: la columna del destino si la página es de dos columnas (canal central vacío).
    static func columnRange(_ page: PDFPage, _ b: CGRect) -> ClosedRange<CGFloat> {
        let cb = page.bounds(for: .cropBox)
        // Canal vertical vacío más ancho cerca del centro (±60 pt, 200 pt de alto): si mide ≥ 6 pt, hay dos columnas.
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
    /// Dibuja `rect` (coords de página, sin girar) en un bitmap acotado en memoria, derecho aunque la página tenga /Rotate.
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
        // draw(with: .cropBox) coloca el origen de la caja (ya girada) en (0,0).
        ctx.translateBy(x: -d.minX, y: -d.minY)
        page.draw(with: .cropBox, to: ctx)
        return ctx.makeImage()
    }

    /// Recorte **vectorial**: un PDF de una página cuyo tamaño es el de `rect` y que dibuja solo esa región de la
    /// página original (fondo blanco, derecho aunque haya /Rotate). Escala sin perder nitidez.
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

    /// Región a mostrar para un enlace interno: ancho completo, desde 60 pt por encima del punto de destino hasta
    /// 150 pt por debajo (hyperref ancla ecuaciones y figuras un poco por encima de ellas). Un destino sin
    /// coordenada ("no especificado") se toma como el inicio de la página.
    public static func linkRegion(_ pt: CGPoint, page: PDFPage) -> CGRect {
        let cb = page.bounds(for: .cropBox)
        let known = pt.y.isFinite && abs(pt.y) < 1e6
        let top = min(cb.maxY, (known ? pt.y : cb.maxY) + 60)
        let bottom = max(cb.minY, top - 210)
        return CGRect(x: cb.minX, y: bottom, width: cb.width, height: max(top - bottom, 20))
    }

    /// ¿La página tiene capa de texto? Si no (escaneado), un recorte vectorial arrastraría la imagen entera de la página.
    public static func hasTextLayer(_ page: PDFPage) -> Bool {
        (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count >= 20
    }

    /// Recorte listo para mostrar: vectorial si la página tiene texto; en escaneados, bitmap a ~3x.
    /// El tamaño de la imagen es el de la región en puntos.
    public static func crop(page: PDFPage, rect: CGRect) -> NSImage? {
        let d = PageGeometry.toDisplay(rect, cb: page.bounds(for: .cropBox), rotation: PageGeometry.rotation(page))
        if hasTextLayer(page), let data = pdfData(page: page, rect: rect), let rep = NSPDFImageRep(data: data) {
            let img = NSImage(size: d.size); img.addRepresentation(rep); return img
        }
        guard let cg = image(page: page, rect: rect, maxPixelWidth: 2400, maxScale: 3) else { return nil }
        return NSImage(cgImage: cg, size: d.size)
    }
}
