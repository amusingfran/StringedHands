import Testing
import Foundation
import AppKit
import PDFKit
import ReaderPDF

@Suite struct EquationIndexTests {
    /// PDF en disco: pág 0 cita (3.14) en prosa, pág 1 la define en el margen, pág 2 la menciona de nuevo.
    func makePDF() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("eqidx-\(UUID().uuidString).pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        func draw(_ t: String, _ x: CGFloat, _ y: CGFloat) {
            let a = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 14)])
            ctx.textPosition = CGPoint(x: x, y: y); CTLineDraw(CTLineCreateWithAttributedString(a), ctx)
        }
        let pages: [[(String, CGFloat, CGFloat)]] = [
            [("Segun la Ec. (3.14) del texto", 72, 700)],
            [("x = y + z", 200, 500), ("(3.14)", 520, 500)],
            [("recordemos Eq. (3.14) arriba", 72, 600)],
        ]
        for p in pages { ctx.beginPDFPage(nil); p.forEach { draw($0.0, $0.1, $0.2) }; ctx.endPDFPage() }
        ctx.closePDF()
        return url
    }
    func ref(_ n: String) -> Reference { Reference(kind: .equation, number: n, range: NSRange(location: 0, length: 0)) }

    @Test func indexBuildsAndRanksStrictFirst() throws {
        let url = try makePDF(); defer { try? FileManager.default.removeItem(at: url) }
        let doc = try #require(PDFDocument(url: url))
        let r = DestinationResolver(document: doc, fileURL: url, documentID: nil)
        let ix = try #require(r.equationIndex)
        #expect(ix.waitUntilReady(timeout: 30))
        let cs = r.detailed(ref("3.14"))
        #expect(cs.count >= 2)
        #expect(cs.first?.destination.page == 1 && cs.first?.strict == true)
        #expect(cs.dropFirst().allSatisfy { !$0.strict })
        #expect(r.resolve(ref("3.14"))?.page == 1)
        #expect(r.candidates(ref("9.99")).isEmpty)
    }

    @Test func fallbackWorksWithoutIndex() throws {
        let url = try makePDF(); defer { try? FileManager.default.removeItem(at: url) }
        let doc = try #require(PDFDocument(url: url))
        let r = DestinationResolver(document: doc)          // sin URL: sin índice, findString
        let cs = r.detailed(ref("3.14"))
        #expect(cs.first?.destination.page == 1 && cs.first?.strict == true)
        #expect(cs.count >= 2)
    }

    @Test func diskCacheIsReused() throws {
        let url = try makePDF(); defer { try? FileManager.default.removeItem(at: url) }
        let id = "test-\(UUID().uuidString)"
        let doc = try #require(PDFDocument(url: url))
        let a = EquationIndex(url: url, pageCount: doc.pageCount, documentID: id)
        a.start(); #expect(a.waitUntilReady(timeout: 30)); #expect(!a.loadedFromDisk)
        let b = EquationIndex(url: url, pageCount: doc.pageCount, documentID: id)
        b.start(); #expect(b.isReady && b.loadedFromDisk)
        #expect(b.hits("3.14").first?.page == 1)
        // pageCount distinto: se reconstruye
        let c = EquationIndex(url: url, pageCount: doc.pageCount + 1, documentID: id)
        c.start(); #expect(c.waitUntilReady(timeout: 30)); #expect(!c.loadedFromDisk)
        if let u = EquationIndex.cacheFileURL(id) { try? FileManager.default.removeItem(at: u) }
    }
}
