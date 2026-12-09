import Foundation
import PDFKit

/// Localiza la entrada de bibliografía de una cita ([12] o Smith|2019a) solo con la capa de texto. Perezoso: una
/// búsqueda por clave (findString) y, la primera vez, la lista de encabezados «Referencias/Bibliografía/Notes»
/// (se pide solo si hay candidatos). El resultado lo cachea DestinationResolver.
/// Todo el trabajo va en una cola serie de utilidad con su PROPIO PDFDocument(url:) (nunca el de la interfaz fuera
/// del hilo principal); se libera tras 3 s sin trabajo. Sin URL (pruebas) se usa el documento dado, también en la cola.
final class CitationResolver {
    private let uiDoc: PDFDocument, url: URL?
    private var own: PDFDocument?
    private var idleWork: DispatchWorkItem?
    private let queue = DispatchQueue(label: "reader.citations", qos: .utility)
    /// Solo se toca dentro de `queue`.
    private var doc: PDFDocument {
        guard let u = url else { return uiDoc }
        if own == nil { own = PDFDocument(url: u) }
        return own ?? uiDoc
    }
    private var headings: [(page: Int, y: CGFloat)]?
    private static let maxHits = 400, maxLines = 8
    private static let headingWords = ["References", "REFERENCES", "Referencias", "REFERENCIAS", "Bibliography", "BIBLIOGRAPHY",
                                       "Bibliografía", "BIBLIOGRAFÍA", "Notes", "NOTES", "Notas", "NOTAS", "Literature Cited", "Works Cited"]

    init(document: PDFDocument, url: URL? = nil) { uiDoc = document; self.url = url }

    /// Bloqueante (refprobe, pruebas): espera a la cola. En la app se usa `candidates(key:completion:)`.
    func candidates(key: String) -> [DestinationResolver.Candidate] { queue.sync { run(key) } }

    /// Fuera del hilo principal; `completion` se llama en el principal.
    func candidates(key: String, completion: @escaping ([DestinationResolver.Candidate]) -> Void) {
        queue.async { [self] in
            let r = run(key)
            DispatchQueue.main.async { completion(r) }
        }
    }

    private func run(_ key: String) -> [DestinationResolver.Candidate] {
        idleWork?.cancel()
        let r = compute(key: key)
        guard url != nil else { return r }
        let w = DispatchWorkItem { [self] in own = nil; MemoryRelief.trim() }
        idleWork = w
        // 30 s: al leer se consultan varias citas seguidas y reabrir el libro repite la extracción de texto (segundos en libros grandes).
        queue.asyncAfter(deadline: .now() + 30, execute: w)
        return r
    }

    private struct Line { let text: String; let bounds: CGRect }
    private struct Entry { let page: PDFPage; let index: Int; let rect: CGRect; let midY: CGFloat; let text: String; let confident: Bool }

    /// Candidatos en orden de página: primero los que están tras un encabezado de referencias (estrictos).
    private func compute(key: String) -> [DestinationResolver.Candidate] {
        let entries: [Entry]
        if let k = CitationParser.parseKey(key) { entries = authorYearEntries(k.surname, k.year, k.suffix) }
        else { entries = numericEntries(key) }
        guard !entries.isEmpty else { return [] }
        let hs = loadHeadings()
        func strict(_ e: Entry) -> Bool { e.confident && hs.contains { $0.page < e.index || ($0.page == e.index && $0.y > e.midY) } }
        let sorted = entries.sorted { $0.index != $1.index ? $0.index < $1.index : $0.midY > $1.midY }
        let cs = sorted.map { DestinationResolver.Candidate(destination: Destination(page: $0.index, rect: $0.rect), strict: strict($0)) }
        return cs.filter(\.strict) + cs.filter { !$0.strict }
    }

    // MARK: Búsqueda

    private func numericEntries(_ n: String) -> [Entry] {
        var out: [Entry] = []
        for term in ["[\(n)]", "\(n)."] {
            for sel in doc.findString(term, withOptions: []).prefix(Self.maxHits) {
                guard let page = sel.pages.first else { continue }
                let b = sel.bounds(for: page)
                guard Self.leftIsEmpty(page, b) else { continue }
                let cols = DestinationResolver.columnRange(page, b)
                let ls = lines(page, b, cols)
                guard let first = ls.first, CitationParser.startsNumericEntry(first.text, number: n) else { continue }
                out.append(entry(page, b, cols, ls, authorYear: false))
            }
            if !out.isEmpty { break }          // «12.» solo si «[12]» no apareció como entrada
        }
        return out
    }

    private func authorYearEntries(_ surname: String, _ year: String, _ suffix: String) -> [Entry] {
        var out: [Entry] = []
        let foldedName = Self.fold(surname)
        for sel in doc.findString(surname, withOptions: [.diacriticInsensitive]).prefix(Self.maxHits) {
            guard let page = sel.pages.first else { continue }
            let b = sel.bounds(for: page)
            guard Self.leftIsEmpty(page, b) else { continue }
            let cols = DestinationResolver.columnRange(page, b)
            let ls = lines(page, b, cols)
            guard let first = ls.first else { continue }
            let f = Self.fold(first.text)
            guard f.hasPrefix(foldedName), !(f.dropFirst(foldedName.count).first?.isLetter ?? false) else { continue }
            let e = entry(page, b, cols, ls, authorYear: true)
            guard CitationParser.containsYear(e.text, year: year, suffix: suffix) else { continue }
            out.append(e)
        }
        return out
    }

    private static func fold(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).folding(options: .diacriticInsensitive, locale: nil) }

    // MARK: Geometría

    private static func text(_ page: PDFPage, x0: CGFloat, x1: CGFloat, _ b: CGRect) -> String {
        guard x1 > x0 else { return "" }
        let band = CGRect(x: x0, y: b.midY - b.height * 0.3, width: x1 - x0, height: b.height * 0.6)
        return (page.selection(for: band)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Nada de texto en los 14 pt a la izquierda: la coincidencia abre su línea (o su columna).
    private static func leftIsEmpty(_ page: PDFPage, _ b: CGRect) -> Bool {
        let cb = page.bounds(for: .cropBox)
        return text(page, x0: max(cb.minX, b.minX - 14), x1: b.minX - 0.5, b).isEmpty
    }

    /// Líneas de la columna desde la de la coincidencia hacia abajo (hasta maxLines + 1), de arriba abajo.
    private func lines(_ page: PDFPage, _ b: CGRect, _ cols: ClosedRange<CGFloat>) -> [Line] {
        let h = max(b.height, 8), cb = page.bounds(for: .cropBox)
        let y0 = max(cb.minY, b.minY - h * 1.6 * CGFloat(Self.maxLines + 1)), y1 = min(cb.maxY, b.maxY + 1)
        guard y1 > y0, let sel = page.selection(for: CGRect(x: cols.lowerBound, y: y0, width: cols.upperBound - cols.lowerBound, height: y1 - y0)) else { return [] }
        let all = sel.selectionsByLine().compactMap { s -> Line? in
            let r = s.bounds(for: page)
            guard let t = s.string, !r.isEmpty else { return nil }
            return Line(text: t.trimmingCharacters(in: .whitespacesAndNewlines), bounds: r)
        }.sorted { $0.bounds.midY > $1.bounds.midY }
        // PDFKit parte una línea visual en trozos cuando hay un hueco (etiqueta «[16]» y texto): se vuelven a unir.
        var merged: [Line] = []
        for l in all {
            if let m = merged.last, abs(m.bounds.midY - l.bounds.midY) < h * 0.5 {
                let (a, c) = m.bounds.minX <= l.bounds.minX ? (m, l) : (l, m)
                merged[merged.count - 1] = Line(text: a.text + " " + c.text, bounds: m.bounds.union(l.bounds))
            } else { merged.append(l) }
        }
        let all2 = merged
        guard let i = all2.firstIndex(where: { abs($0.bounds.midY - b.midY) < h * 0.7 }) else { return [] }
        return Array(all2[i...])
    }

    /// Desde la primera línea hasta justo antes de la siguiente entrada (o 8 líneas), a todo el ancho de la columna.
    private func entry(_ page: PDFPage, _ b: CGRect, _ cols: ClosedRange<CGFloat>, _ ls: [Line], authorYear: Bool) -> Entry {
        let first = ls[0], pitch = max(first.bounds.height, 8)
        var last = first, hanging = false, ended = false, used = [first.text]
        for (n, l) in ls.dropFirst().prefix(Self.maxLines - 1).enumerated() {
            if last.bounds.minY - l.bounds.maxY > pitch * 1.6 { ended = true; break }                 // hueco: otra cosa
            if n == 0 { hanging = l.bounds.minX > first.bounds.minX + 3 }                            // sangría francesa: la 2.ª línea entra
            if authorYear {
                if l.bounds.minX <= first.bounds.minX + 1, hanging || Self.looksLikeNewAuthorEntry(prev: last.text, line: l.text) { ended = true; break }
            } else if CitationParser.startsAnyNumericEntry(l.text) { break }
            last = l; if used.count < 4 { used.append(l.text) }       // el año se busca en las ~4 primeras líneas de la entrada
        }
        // Autor–año: solo es entrada fiable si tiene sangría francesa o termina en el comienzo de otra entrada
        // (así «Kroll and Kelley (1971). Si dejamos…», prosa a principio de línea, queda como mención).
        let confident = !authorYear || hanging || ended
        let cb = page.bounds(for: .cropBox)
        let y0 = max(cb.minY, last.bounds.minY - 2), y1 = min(cb.maxY, first.bounds.maxY + 1.5)
        return Entry(page: page, index: doc.index(for: page),
                     rect: CGRect(x: cols.lowerBound, y: y0, width: cols.upperBound - cols.lowerBound, height: max(y1 - y0, 20)), midY: b.midY, text: used.joined(separator: " "), confident: confident)
    }

    /// Sin sangría francesa: una entrada nueva sigue a una línea que acaba en punto, dígito o paréntesis y empieza «Apellido, X.».
    private static func looksLikeNewAuthorEntry(prev: String, line: String) -> Bool {
        guard let c = prev.last, ".)0123456789".contains(c) else { return false }
        return line.range(of: #"^[A-ZÀ-ÝĀ-ž][\p{L}'’\-]+,\s+[A-Z]"#, options: .regularExpression) != nil
    }

    // MARK: Encabezados

    /// Encabezados de lista de referencias (en orden de página): palabra suelta al inicio de línea, con a lo sumo un número delante.
    private func loadHeadings() -> [(page: Int, y: CGFloat)] {
        if let h = headings { return h }
        var out: [(page: Int, y: CGFloat)] = []
        for w in Self.headingWords {
            for sel in doc.findString(w, withOptions: []).prefix(Self.maxHits) {
                guard let page = sel.pages.first else { continue }
                let b = sel.bounds(for: page), cb = page.bounds(for: .cropBox)
                if !Self.text(page, x0: max(cb.minX, b.maxX + 0.5), x1: min(cb.maxX, b.maxX + 12), b).isEmpty { continue }
                let left = Self.text(page, x0: max(cb.minX, b.minX - 40), x1: b.minX - 0.5, b)
                let ll = left.lowercased()
                if !left.allSatisfy({ $0.isNumber || ".·: ".contains($0) }) && !ll.hasPrefix("cap") { continue }
                out.append((doc.index(for: page), b.midY))
            }
        }
        out.sort { $0.page != $1.page ? $0.page < $1.page : $0.y > $1.y }
        headings = out
        return out
    }
}
