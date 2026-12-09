import Testing
import Foundation
import AppKit
import PDFKit
import ReaderPDF

@Suite struct CorePDFTests {
    /// PDF sintético con texto real: PDFKit lo abre y encuentra la cadena en la página correcta.
    @Test func pdfKitFindsTextInSyntheticPDF() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        for text in ["primera pagina", "ecuacion (3.14) aqui"] {
            ctx.beginPDFPage(nil)
            let attr = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 18)])
            ctx.textPosition = CGPoint(x: 72, y: 700)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        let doc = try #require(PDFDocument(data: data as Data))
        #expect(doc.pageCount == 2)
        let hits = doc.findString("(3.14)", withOptions: [])
        #expect(hits.count == 1)
        #expect(doc.index(for: try #require(hits.first?.pages.first)) == 1)
    }
}
