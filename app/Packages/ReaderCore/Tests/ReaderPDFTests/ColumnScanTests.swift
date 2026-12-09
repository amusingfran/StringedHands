import Testing
import Foundation
import AppKit
import PDFKit
import CoreText
import ReaderPDF

@Suite struct ColumnScanTests {
    /// Página 600×800 con bloques de texto (CoreText) en las columnas dadas (x, ancho) y un título a todo el ancho.
    func makeDoc(columns: [(CGFloat, CGFloat)]) throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 600, height: 800)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
        func line(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat = 11) {
            let f = CTFontCreateWithName("Courier" as CFString, size, nil)
            let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: NSColor.black])
            ctx.textPosition = CGPoint(x: x, y: y); CTLineDraw(CTLineCreateWithAttributedString(a), ctx)
        }
        _ = font
        line(String(repeating: "TITULO ", count: 9), x: 40, y: 750, size: 14)       // a todo el ancho
        for (x, w) in columns {
            let n = Int(w / 6.6)
            for k in 0..<45 { line(String(repeating: "m", count: n), x: x, y: 700 - CGFloat(k) * 14) }
        }
        ctx.endPDFPage(); ctx.closePDF()
        return try #require(PDFDocument(data: data as Data))
    }

    @Test func twoColumns() throws {
        let doc = try makeDoc(columns: [(50, 230), (320, 230)])
        let cols = ColumnScan.columns(of: try #require(doc.page(at: 0)))
        #expect(cols.count == 2)
        #expect(cols[0].maxX < cols[1].minX)
        #expect(abs(cols[0].minX - 50) < 12 && abs(cols[1].maxX - 550) < 14)
        #expect(cols[0].height > 400)
    }

    @Test func singleColumn() throws {
        let doc = try makeDoc(columns: [(60, 480)])
        let cols = ColumnScan.columns(of: try #require(doc.page(at: 0)))
        #expect(cols.count == 1)
        #expect(cols[0].width > 420)
    }
}
