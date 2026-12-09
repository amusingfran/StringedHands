import Testing
import Foundation
@testable import ReaderKit

/// Página de biblioteca: búsqueda plegada sobre todos los campos, filtros rápidos, «Seguir leyendo», diff incremental,
/// medidas de la cuadrícula, color de las portadas tipográficas, OPF, caché de metadatos, notas y progreso.
@Suite struct LibraryPageTests {
    func item(_ t: String, a: String? = nil, path: String? = nil, page: Int? = nil, n: Int? = nil, opened: Double? = nil,
              tags: [String] = [], series: String? = nil, publisher: String? = nil, ids: [String] = [],
              scanned: Bool? = nil, notes: Int? = nil) -> LibraryItem {
        LibraryItem(path: path ?? "/x/\(t).pdf", title: t, author: a, pageCount: n, lastPage: page, lastOpened: opened.map { Date(timeIntervalSince1970: $0) },
                    added: Date(timeIntervalSince1970: 0), tags: tags, series: series, publisher: publisher, identifiers: ids, isScanned: scanned, notesCount: notes)
    }
    func titles(_ q: LibraryQuery, _ items: [LibraryItem]) -> [String] { q.apply(items).map(\.title) }

    @Test func searchFoldsTagsSeriesPublisherAndIdentifiers() {
        let items = [item("Óptica cuántica", a: "María Pérez", tags: ["Física", "Láseres"], series: "Curso Avanzado", publisher: "Editorial Ñandú", ids: ["9780132350884", "10.1000/XYZ"]),
                     item("Cocina", a: "Juan", tags: ["Recetas"])]
        func q(_ t: String) -> [String] { titles(LibraryQuery(text: t, sort: .title), items) }
        #expect(q("fisica") == ["Óptica cuántica"])          // etiqueta, sin diacríticos
        #expect(q("LASERES") == ["Óptica cuántica"])          // mayúsculas
        #expect(q("avanzado") == ["Óptica cuántica"])         // serie
        #expect(q("nandu") == ["Óptica cuántica"])            // editorial
        #expect(q("978013235") == ["Óptica cuántica"])        // ISBN
        #expect(q("10.1000/xyz") == ["Óptica cuántica"])      // DOI
        #expect(q("maria laseres") == ["Óptica cuántica"])    // varias palabras: todas deben aparecer
        #expect(q("maria recetas").isEmpty)
        #expect(q("recetas") == ["Cocina"])
        #expect(q("  ").count == 2)
    }

    @Test func keyIsPrecomputedAndRefreshable() {
        var it = item("Álgebra", a: "Ñu")
        #expect(it.searchKey.contains("algebra") && it.searchKey.contains("nu"))
        it.tags = ["Nueva"]; #expect(!it.searchKey.contains("nueva"))      // la clave no se recalcula sola
        it.rebuildKey(); #expect(it.searchKey.contains("nueva"))
        #expect(!item("A", a: "B").searchKey.contains("\u{1}x"))
    }

    @Test func filters() {
        let items = [item("Empezado", page: 9, n: 100, notes: 0), item("Terminado", page: 99, n: 100), item("Nuevo"), item("Primera pág", page: 0, n: 10),
                     item("Notas", notes: 3), item("Escaneado", scanned: true), item("Con texto", scanned: false)]
        func f(_ k: LibraryFilter) -> [String] { titles(LibraryQuery(sort: .title, filter: k), items) }
        #expect(f(.all).count == 7)
        #expect(f(.inProgress) == ["Empezado"])               // ni terminado ni solo la primera página
        #expect(f(.withNotes) == ["Notas"])
        #expect(f(.scanned) == ["Escaneado"])                 // desconocido (nil) no cuenta
        #expect(titles(LibraryQuery(text: "esc", sort: .title, filter: .scanned), items) == ["Escaneado"])
        #expect(titles(LibraryQuery(text: "esc", sort: .title, filter: .withNotes), items).isEmpty)
        #expect(LibraryFilter.allCases.map { L("lib.filter.\($0.rawValue)", bundle: Loc.bundle(lang: "en")) } == ["All", "In Progress", "With Notes", "Scanned"])
    }

    @Test func continueReadingPicksFiveMostRecentInProgress() {
        var items: [LibraryItem] = []
        for i in 0..<8 { items.append(item("L\(i)", page: 5, n: 100, opened: Double(i))) }
        items.append(item("Terminado", page: 99, n: 100, opened: 100))          // terminado: no
        items.append(item("Sin progreso", opened: 101))                         // sin progreso: no
        items.append(item("Sin fecha", page: 5, n: 100))                        // nunca abierto: no
        let c = LibraryQuery.continueReading(items)
        #expect(c.map(\.title) == ["L7", "L6", "L5", "L4", "L3"])
        #expect(LibraryQuery.continueReading(items, limit: 2).count == 2)
        #expect(LibraryQuery.continueReading([]).isEmpty)
    }

    @Test func placeholderHueIsDeterministicAndSpread() {
        #expect(CoverPlaceholder.hue(for: "Óptica cuántica") == CoverPlaceholder.hue(for: "  optica CUANTICA "))
        #expect(CoverPlaceholder.hue(for: "Óptica cuántica") == Double(319) / 360)                   // fijo entre ejecuciones (FNV-1a, no hashValue)
        #expect(CoverPlaceholder.index(for: "Óptica cuántica", count: 8) == CoverPlaceholder.index(for: "  optica CUANTICA ", count: 8))
        #expect(Set((0..<60).map { CoverPlaceholder.index(for: "Libro \($0)", count: 8) }).count >= 6)
        let hues = Set((0..<50).map { CoverPlaceholder.hue(for: "Libro \($0)") })
        #expect(hues.count > 25 && hues.allSatisfy { $0 >= 0 && $0 < 1 })
    }

    // MARK: diff
    func paths(_ n: [String]) -> [LibraryItem] { n.map { item($0, path: $0) } }
    func check(_ old: [String], _ new: [String]) {
        let d = LibraryDiff.compute(old: paths(old), new: paths(new))
        #expect(d.apply(to: old, newCount: new.count, newPaths: new) == new.map { Optional($0) }, "\(old) → \(new)")
    }

    @Test func diffBasics() {
        let a = paths(["a", "b", "c"])
        #expect(LibraryDiff.compute(old: a, new: a).isEmpty)
        let ins = LibraryDiff.compute(old: a, new: paths(["a", "x", "b", "c"]))
        #expect(ins.inserts == [1] && ins.deletes.isEmpty && ins.moves.isEmpty)
        let del = LibraryDiff.compute(old: a, new: paths(["a", "c"]))
        #expect(del.deletes == [1] && del.inserts.isEmpty && del.moves.isEmpty)
        let mv = LibraryDiff.compute(old: paths(["a", "b", "c", "d"]), new: paths(["b", "c", "d", "a"]))
        #expect(mv.moves.count == 1 && mv.moves[0].from == 0 && mv.moves[0].to == 3)
        // Mismo libro con otro título: sigue en su sitio, solo «cambió» (la celda se reconfigura, no se recrea).
        var b = a; b[1].title = "Otro"
        let ch = LibraryDiff.compute(old: a, new: b)
        #expect(ch.changed == [1] && ch.structuralCount == 0)
    }

    @Test func diffAppliesCoherently() {
        check([], ["a", "b"]); check(["a", "b"], []); check(["a", "b", "c"], ["c", "b", "a"])
        check(["a", "b", "c", "d", "e"], ["e", "x", "a", "c", "y", "b"])
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let pool = (0..<30).map(String.init)
            let old = Array(pool.shuffled(using: &rng).prefix(Int.random(in: 0...20, using: &rng)))
            let new = Array(pool.shuffled(using: &rng).prefix(Int.random(in: 0...20, using: &rng)))
            check(old, new)
        }
    }

    @Test func gridMetrics() {
        #expect(LibraryGridMetrics.columns(width: 100) == 1)
        #expect(LibraryGridMetrics.columns(width: 120) == 1 && LibraryGridMetrics.columns(width: 267) == 1)
        #expect(LibraryGridMetrics.columns(width: 268) == 2)                         // 2 × 120 + 28
        #expect(LibraryGridMetrics.coverWidth(width: 100) == 120)                    // mínimo
        #expect(LibraryGridMetrics.coverWidth(width: 268) == 120)
        #expect(LibraryGridMetrics.coverWidth(width: 300) == 136)                    // (300 - 28) / 2
        for w in stride(from: 130.0, through: 2000, by: 37) {
            let n = CGFloat(LibraryGridMetrics.columns(width: w)), c = LibraryGridMetrics.coverWidth(width: w)
            #expect(c >= 120 && n * c + (n - 1) * 20 <= max(w, 120) + 0.001, "ancho \(w)")
        }
        #expect(LibraryGridMetrics.coverHeight(width: 268) == 180)                   // 2:3
        #expect(LibraryGridMetrics.pixelBucket(1) == 64 && LibraryGridMetrics.pixelBucket(240) == 256 && LibraryGridMetrics.pixelBucket(256) == 256)
        #expect(LibraryGridMetrics.rows(count: 0, columns: 3) == 0 && LibraryGridMetrics.rows(count: 7, columns: 3) == 3)
    }

    @Test func filtersWrapWithinNarrowGridWithoutChangingOrder() {
        let widths: [CGFloat] = [38, 88, 85, 71]
        let wide = LibraryGridMetrics.filterFrames(widths: widths, width: 294, height: 26, gap: 4)
        #expect(wide.map(\.minY) == [0, 0, 0, 0])
        #expect(wide.last?.maxX == 294)

        let narrow = LibraryGridMetrics.filterFrames(widths: widths, width: 242, height: 26, gap: 4)
        #expect(narrow.map(\.minY) == [0, 0, 0, 30])
        #expect(narrow.map(\.width) == widths)
        #expect(narrow.allSatisfy { $0.maxX <= 242 })
        #expect(narrow.last?.minX == 0 && narrow.last?.maxY == 56)
    }

    // MARK: OPF y caché
    @Test func opfParsesSearchableFieldsButNotDescription() {
        let xml = """
        <package xmlns:opf='http://www.idpf.org/2007/opf'><metadata xmlns:dc='http://purl.org/dc/elements/1.1/'>
        <dc:title>T</dc:title><dc:creator>A</dc:creator><dc:publisher> Ed </dc:publisher>
        <dc:subject>Uno</dc:subject><dc:subject>Dos</dc:subject><dc:description>MUY LARGA</dc:description>
        <dc:identifier opf:scheme='ISBN'>123</dc:identifier><dc:identifier opf:scheme='DOI'>10.1/x</dc:identifier><dc:identifier opf:scheme='uuid'>zzz</dc:identifier>
        <meta name='calibre:series' content='Saga'/></metadata></package>
        """
        let m = OPFParser.parseFull(Data(xml.utf8))
        #expect(m.title == "T" && m.author == "A" && m.publisher == "Ed" && m.series == "Saga")
        #expect(m.tags == ["Uno", "Dos"] && m.identifiers == ["123", "10.1/x"])
        let old = OPFParser.parse(Data(xml.utf8)); #expect(old.title == "T" && old.author == "A")
    }

    @Test func metadataCacheSchemaAndSingleDecode() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("meta-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var c = MetadataCache(url: url)
        c.save(); #expect(!FileManager.default.fileExists(atPath: url.path))        // sin cambios no escribe
        c.set(.init(size: 1, mtime: 2, documentID: "d", title: "T", tags: ["a"]), path: "/p")
        c.save(); #expect(FileManager.default.fileExists(atPath: url.path))
        var again = MetadataCache(url: url)
        #expect(again.entry(path: "/p", size: 1, mtime: 2)?.tags == ["a"])
        #expect(again.entry(path: "/p", size: 1, mtime: 3) == nil)
        // Una entrada de una versión anterior (sin esquema) se vuelve a leer del PDF.
        let old = #"{"version":1,"order":["/q"],"entries":{"/q":{"size":1,"mtime":2,"documentID":"d","title":"T"}}}"#
        try Data(old.utf8).write(to: url)
        var legacy = MetadataCache(url: url)
        #expect(legacy.entry(path: "/q", size: 1, mtime: 2) == nil && legacy.count == 1)
    }

    @Test func notesCounterAndStamp() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for d in ["annotations", "pins", "notes"] { try FileManager.default.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
        #expect(NotesCounter.count(documentID: "x", root: root) == 0 && NotesCounter.stamp(documentID: "x", root: root) == 0)
        try Data(#"[{"id":1},{"id":2}]"#.utf8).write(to: root.appendingPathComponent("annotations/x.json"))
        try Data(#"{"version":1,"pins":[{"id":"a"}]}"#.utf8).write(to: root.appendingPathComponent("pins/x.json"))
        try Data(#"{"summary":" resumen ","comments":{}}"#.utf8).write(to: root.appendingPathComponent("notes/x.json"))
        #expect(NotesCounter.count(documentID: "x", root: root) == 4)
        let s1 = NotesCounter.stamp(documentID: "x", root: root); #expect(s1 > 0)
        try Data(#"{"summary":"  ","comments":{}}"#.utf8).write(to: root.appendingPathComponent("notes/x.json"))
        #expect(NotesCounter.count(documentID: "x", root: root) == 3)
        #expect(NotesCounter.stamp(documentID: "x", root: root) != s1)
    }

    @Test func sessionProgressIsCachedByFileStamp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        SessionProgressCache.clear()
        #expect(SessionProgressCache.lookup(documentID: "n", directory: dir) == nil)
        let store = SessionStore(directory: dir, documentID: "n")
        store.save(SessionState(page: 4, x: 0, y: 0, scale: nil, autoCrop: false, pageCount: 10))
        // Cambiar el contenido sin cambiar la fecha no relee (se sirve de la caché); con otra fecha, sí.
        let file = dir.appendingPathComponent("n.json")
        let stamp = Date(timeIntervalSince1970: 1_000_000)           // segundo entero: sin pérdida de precisión
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: file.path)
        #expect(SessionProgressCache.lookup(documentID: "n", directory: dir)?.page == 4)
        store.save(SessionState(page: 7, x: 0, y: 0, scale: nil, autoCrop: false, pageCount: 10))
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: file.path)
        #expect(SessionProgressCache.lookup(documentID: "n", directory: dir)?.page == 4)
        try FileManager.default.setAttributes([.modificationDate: stamp.addingTimeInterval(5)], ofItemAtPath: file.path)
        #expect(SessionProgressCache.lookup(documentID: "n", directory: dir)?.page == 7)
        SessionProgressCache.clear()
    }
}
