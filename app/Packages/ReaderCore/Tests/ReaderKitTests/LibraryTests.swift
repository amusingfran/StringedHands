import Testing
import Foundation
@testable import ReaderKit

@Suite struct LibraryTests {
    func tmp() -> URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lib-\(UUID().uuidString)") }
    func item(_ t: String, a: String? = nil, last: Date? = nil, page: Int? = nil, n: Int? = nil, added: Double = 0, path: String? = nil) -> LibraryItem {
        LibraryItem(path: path ?? "/x/\(t).pdf", title: t, author: a, pageCount: n, lastPage: page, lastOpened: last, added: Date(timeIntervalSince1970: added))
    }

    @Test func progress() {
        #expect(item("a", page: 9, n: 100).progress == 0.1)
        #expect(item("a", page: 500, n: 100).progress == 1)
        #expect(item("a", page: -5, n: 100).progress == 0)
        #expect(item("a", page: 1, n: nil).progress == nil)
        #expect(item("a", page: nil, n: 10).progress == nil)
        #expect(item("a", page: 1, n: 0).progress == nil)
    }

    @Test func sortTitles() {
        #expect(LibrarySort.allCases.map { L("sort.\($0.rawValue)", bundle: Loc.bundle(lang: "es")) } == ["Última lectura", "Título", "Autor", "Progreso", "Añadido"])
        #expect(LibrarySort.allCases.map { L("sort.\($0.rawValue)", bundle: Loc.bundle(lang: "en")) } == ["Last Read", "Title", "Author", "Progress", "Added"])
    }

    @Test func filterFolds() {
        let items = [item("Álgebra Lineal", a: "Pérez"), item("Cálculo", a: "Gómez"), item("Otro", path: "/x/ÑANDÚ.pdf")]
        let q = { (t: String) in LibraryQuery(text: t, sort: .title).apply(items).map(\.title) }
        #expect(q("algebra") == ["Álgebra Lineal"])
        #expect(q("GOMEZ") == ["Cálculo"])
        #expect(q("nandu") == ["Otro"])
        #expect(q("  ") .count == 3)
        #expect(q("zzz").isEmpty)
    }

    @Test func sorts() {
        let d = { Date(timeIntervalSince1970: $0) }
        let items = [item("B", a: "Z", last: d(1), page: 0, n: 10, added: 1), item("A", a: nil, last: nil, added: 3),
                     item("C", a: "Y", last: d(5), page: 9, n: 10, added: 2), item("D", a: "Y", last: nil, added: 2)]
        func s(_ k: LibrarySort) -> [String] { LibraryQuery(text: "", sort: k).apply(items).map(\.title) }
        #expect(s(.recent) == ["C", "B", "A", "D"])
        #expect(s(.title) == ["A", "B", "C", "D"])
        #expect(s(.author) == ["C", "D", "B", "A"])
        #expect(s(.progress) == ["C", "B", "A", "D"])
        #expect(s(.added) == ["A", "C", "D", "B"])
        let nat = [item("Libro 10"), item("Libro 2")]
        #expect(LibraryQuery(text: "", sort: .title).apply(nat).map(\.title) == ["Libro 2", "Libro 10"])
    }

    @Test func recents() throws {
        let dir = tmp(), st = RecentsStore(directory: dir)
        #expect(st.load().isEmpty)
        st.record(path: "/a", documentID: "A", date: Date(timeIntervalSince1970: 1))
        st.record(path: "/b", documentID: "B", date: Date(timeIntervalSince1970: 2))
        st.record(path: "/a2", documentID: "A", date: Date(timeIntervalSince1970: 3))
        #expect(st.load().map(\.documentID) == ["A", "B"])
        #expect(st.load()[0].path == "/a2")
        #expect(st.load()[0].lastOpened == Date(timeIntervalSince1970: 3))
        let raw = try String(contentsOf: dir.appendingPathComponent("recents.json"), encoding: .utf8)
        #expect(raw.contains("\"version\":1") && raw.contains("\"items\""))
        st.prune { $0 != "/b" }
        #expect(st.load().map(\.documentID) == ["A"])
        st.remove(documentID: "A")
        #expect(st.load().isEmpty)
    }

    @Test func recentsCap() {
        let st = RecentsStore(directory: tmp())
        for i in 0..<60 { st.record(path: "/\(i)", documentID: "\(i)") }
        let l = st.load()
        #expect(l.count == 50 && l[0].documentID == "59" && l[49].documentID == "10")
    }

    @Test func recentsCorruptIsEmpty() throws {
        let dir = tmp()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("basura".utf8).write(to: dir.appendingPathComponent("recents.json"))
        let st = RecentsStore(directory: dir)
        #expect(st.load().isEmpty)
        st.record(path: "/a", documentID: "A")
        #expect(st.load().count == 1)
    }

    @Test func metadataCache() {
        let url = tmp().appendingPathComponent("meta.json")
        var c = MetadataCache(url: url)
        #expect(c.entry(path: "/a", size: 1, mtime: 2) == nil)
        let e = MetadataCache.Entry(size: 1, mtime: 2, documentID: "id", title: "T", author: "A", pageCount: 9)
        c.set(e, path: "/a")
        #expect(c.entry(path: "/a", size: 1, mtime: 2) == e)
        #expect(c.entry(path: "/a", size: 2, mtime: 2) == nil)
        #expect(c.entry(path: "/a", size: 1, mtime: 3) == nil)
        c.save()
        var d = MetadataCache(url: url)
        #expect(d.entry(path: "/a", size: 1, mtime: 2) == e)
    }

    @Test func metadataCacheBounded() {
        var c = MetadataCache(url: tmp().appendingPathComponent("m.json"))
        for i in 0..<(MetadataCache.maxEntries + 5) { c.set(.init(size: 1, mtime: 1), path: "/\(i)") }
        #expect(c.count == MetadataCache.maxEntries)
        #expect(c.entry(path: "/0", size: 1, mtime: 1) == nil)
        #expect(c.entry(path: "/\(MetadataCache.maxEntries + 4)", size: 1, mtime: 1) != nil)
    }

    @Test func opf() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">
        <dc:title>Cien años de soledad</dc:title><dc:creator opf:role="aut">Gabriel García Márquez</dc:creator><dc:creator>Otro</dc:creator>
        </metadata></package>
        """
        let r = OPFParser.parse(Data(xml.utf8))
        #expect(r.title == "Cien años de soledad" && r.author == "Gabriel García Márquez")
        let bad = OPFParser.parse(Data("no xml".utf8))
        #expect(bad.title == nil && bad.author == nil)
    }

    @Test func preferences() {
        let name = "lib-\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: name)!
        defer { ud.removePersistentDomain(forName: name) }
        let p = LibraryPreferences(defaults: ud)
        #expect(p.folder == nil && p.source == .recents && p.viewMode == .grid && p.sort == .recent)
        p.folder = "/Users/x/Libros"; p.source = .folder; p.viewMode = .list; p.sort = .author
        let q = LibraryPreferences(defaults: ud)
        #expect(q.folder == "/Users/x/Libros" && q.source == .folder && q.viewMode == .list && q.sort == .author)
        p.folder = nil
        #expect(q.folder == nil)
        ud.set("basura", forKey: "librarySort")
        #expect(q.sort == .recent)
    }

    @Test func sessionOldJSONDecodes() throws {
        let old = Data(#"{"page":7,"x":10,"y":20,"scale":1.5,"autoCrop":true}"#.utf8)
        let s = try JSONDecoder().decode(SessionState.self, from: old)
        #expect(s.page == 7 && s.pageCount == nil && s.lastOpened == nil)
        let n = SessionState(page: 1, x: 0, y: 0, scale: nil, autoCrop: false, pageCount: 300, lastOpened: Date(timeIntervalSince1970: 100))
        let back = try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(n))
        #expect(back == n)
    }
}
