import Testing
import Foundation
import AppKit
import PDFKit
import ReaderPDF

@Suite struct AnnotationPDFTests {
    func tmp() -> URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ann-\(UUID().uuidString)") }

    @Test func noteIconKeepsTwentyScreenPointsAtAnyZoom() {
        let stored = CGRect(x: 100, y: 580, width: 20, height: 20)       // esquina superior izquierda = (100, 600)
        for z in [0.5, 1, 2, 4] as [CGFloat] {
            let b = AnnotationRenderer.noteIconBounds(stored, scale: z)
            #expect(abs(b.width * z - 20) < 0.001 && abs(b.height * z - 20) < 0.001)
            #expect(b.minX == 100 && b.maxY == 600)
        }
        let rec = AnnotationBuilder.noteRecord(page: 0, at: CGPoint(x: 100, y: 600), color: RGBA(1, 0.8, 0))
        #expect(AnnotationRenderer.make(rec, noteScale: 2)?.bounds.width == 10)
    }

    func makePDF() throws -> (URL, PDFDocument) {
        let url = tmp().appendingPathExtension("pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
        for t in ["la fotocoherencia importa mucho", "segunda pagina con fotocoherencia"] {
            ctx.beginPDFPage(nil)
            let a = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 18)])
            ctx.textPosition = CGPoint(x: 72, y: 700); CTLineDraw(CTLineCreateWithAttributedString(a), ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return (url, try #require(PDFDocument(url: url)))
    }

    /// PDFKit adds its own "Popup" to each note: it doesn't count as one of our annotations.
    func visible(_ p: PDFPage) -> [PDFAnnotation] { p.annotations.filter { $0.type != "Popup" } }

    @Test func buildsRendersAndExports() throws {
        let (url, doc) = try makePDF()
        let sel = try #require(doc.findString("fotocoherencia", withOptions: []).first)
        var recs = AnnotationBuilder.records(from: sel, in: doc, kind: .highlight, color: RGBA(1, 0.9, 0, 0.5))
        recs += AnnotationBuilder.records(from: try #require(doc.findString("fotocoherencia", withOptions: []).last), in: doc, kind: .underline, color: RGBA(0, 0, 1))
        recs.append(AnnotationBuilder.noteRecord(page: 0, at: CGPoint(x: 300, y: 600), color: RGBA(1, 0.8, 0)))
        #expect(recs.count == 3 && Set(recs.map(\.page)) == [0, 1])

        AnnotationRenderer.sync(recs, into: doc)
        #expect(visible(doc.page(at: 0)!).count == 2)                // resaltado + nota
        #expect(visible(doc.page(at: 1)!).count == 1)                // subrayado
        AnnotationRenderer.sync(recs, into: doc)                        // sincronizar dos veces no duplica
        #expect(visible(doc.page(at: 0)!).count == 2)
        let hl = try #require(doc.page(at: 0)!.annotations.first { $0.type == "Highlight" })
        #expect(hl.color.alphaComponent > 0.4 && hl.color.alphaComponent < 0.6)
        #expect(AnnotationRenderer.isOurs(hl) == recs[0].id)

        let out = tmp().appendingPathExtension("pdf")
        try AnnotationExporter.export(source: url, records: recs, to: out)
        let re = try #require(PDFDocument(url: out))
        #expect(re.page(at: 0)!.annotations.map(\.type).contains("Highlight"))
        #expect(re.page(at: 1)!.annotations.map(\.type).contains("Underline"))
        #expect(PDFDocument(url: url)!.page(at: 0)!.annotations.isEmpty)   // el original sigue intacto
    }
}
