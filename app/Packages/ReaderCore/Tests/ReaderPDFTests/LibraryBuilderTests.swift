import Testing
import Foundation
import CoreGraphics
@testable import ReaderPDF

@Suite struct LibraryBuilderTests {
    private func makePDF(_ url: URL) {
        var box = CGRect(x: 0, y: 0, width: 200, height: 300)
        let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
        for _ in 0..<3 { ctx.beginPDFPage(nil); ctx.endPDFPage() }
        ctx.closePDF()
    }

    @Test func itemUsesFileNameWithoutEntry() {
        let f = ScannedFile(url: URL(fileURLWithPath: "/tmp/Mi libro.pdf"), size: 10, mtime: 1, created: Date(timeIntervalSince1970: 5))
        let it = LibraryBuilder.item(file: f, entry: nil, session: nil)
        #expect(it.title == "Mi libro" && it.progress == nil && it.size == 10)
    }

    @Test func itemCombinesEntryAndSession() {
        let f = ScannedFile(url: URL(fileURLWithPath: "/tmp/a.pdf"), size: 10, mtime: 1, created: Date())
        let e = MetadataCache.Entry(size: 10, mtime: 1, documentID: "id", title: "T", author: "A", pageCount: 10)
        let s = SessionState(page: 4, x: 0, y: 0, scale: nil, autoCrop: false, pageCount: nil, lastOpened: Date(timeIntervalSince1970: 9))
        let it = LibraryBuilder.item(file: f, entry: e, session: s)
        #expect(it.title == "T" && it.author == "A" && it.documentID == "id")
        #expect(it.progress == 0.5 && it.lastOpened == Date(timeIntervalSince1970: 9))
    }

    @Test func resolveReadsOPFAndCaches() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pdf = dir.appendingPathComponent("x.pdf"); makePDF(pdf)
        let opf = "<?xml version='1.0'?><package><metadata xmlns:dc='http://purl.org/dc/elements/1.1/'><dc:title>Del OPF</dc:title><dc:creator>Autora</dc:creator><dc:publisher>Editorial X</dc:publisher><dc:subject>Física</dc:subject><dc:subject>Óptica</dc:subject><dc:identifier opf:scheme='ISBN' xmlns:opf='http://www.idpf.org/2007/opf'>9780132350884</dc:identifier><dc:identifier opf:scheme='calibre' xmlns:opf='http://www.idpf.org/2007/opf'>uuid-ruido</dc:identifier><dc:description>texto largo que no se guarda</dc:description><meta name='calibre:series' content='Serie Z'/></metadata></package>"
        try opf.write(to: dir.appendingPathComponent("metadata.opf"), atomically: true, encoding: .utf8)
        let f = try #require(FolderScanner.scan(dir).first)
        var cache = MetadataCache(url: dir.appendingPathComponent("meta.json"))
        let e = LibraryBuilder.resolve(f, cache: &cache)
        #expect(e.title == "Del OPF" && e.author == "Autora" && e.pageCount == 3 && e.documentID != nil)
        #expect(e.tags == ["Física", "Óptica"] && e.publisher == "Editorial X" && e.series == "Serie Z" && e.identifiers == ["9780132350884"])
        #expect(e.hasCover == false && e.schema == MetadataCache.schema)
        #expect(cache.entry(path: f.url.path, size: f.size, mtime: f.mtime) == e)
        // El elemento hereda lo buscable (la descripción del OPF no se guarda en ninguna parte).
        let it = LibraryBuilder.item(file: f, entry: e, session: nil)
        #expect(it.searchKey.contains("editorial x") && it.searchKey.contains("9780132350884") && it.searchKey.contains("fisica"))
        #expect(!it.searchKey.contains("texto largo"))
        #expect(LibraryBuilder.scannedFile(path: pdf.path)?.size == f.size)
        #expect(LibraryBuilder.scannedFile(path: dir.appendingPathComponent("no.pdf").path) == nil)
    }
}
