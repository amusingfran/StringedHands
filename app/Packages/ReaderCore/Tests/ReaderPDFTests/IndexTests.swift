import Testing
import Foundation
import AppKit
import PDFKit
import ReaderPDF

@Suite struct IndexTests {
    func tmp() -> URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("idx-\(UUID().uuidString)") }

    // MARK: Synthetic PDFs
    func writePDF(_ url: URL, pages: Int, draw: (CGContext, Int) -> Void) {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
        for i in 0..<pages { ctx.beginPDFPage(nil); draw(ctx, i); ctx.endPDFPage() }
        ctx.closePDF()
    }
    func text(_ ctx: CGContext, _ t: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 14) {
        let a = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: size)])
        ctx.textPosition = CGPoint(x: x, y: y); CTLineDraw(CTLineCreateWithAttributedString(a), ctx)
    }
    func textPDF(pages: Int = 20) -> URL {
        let url = tmp().appendingPathExtension("pdf")
        writePDF(url, pages: pages) { ctx, i in
            text(ctx, "relleno de la pagina \(i + 1) con texto suficiente", 72, 700)
            if i == 14 {
                text(ctx, "x = y + z", 200, 500); text(ctx, "(3.14)", 520, 500)
                text(ctx, "Fig. 2. Montaje experimental", 72, 300)
                text(ctx, "2.1 Preliminares", 72, 150)
            }
        }
        return url
    }
    /// Image page without a text layer: the text is drawn to a bitmap and the bitmap is pasted into the PDF.
    func scannedPDF() -> URL {
        let url = tmp().appendingPathExtension("pdf")
        let s: CGFloat = 3, W = Int(612 * s), H = Int(792 * s)
        let bm = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        bm.setFillColor(gray: 1, alpha: 1); bm.fill(CGRect(x: 0, y: 0, width: W, height: H))
        bm.setFillColor(gray: 0, alpha: 1)
        func put(_ t: String, _ x: CGFloat, _ y: CGFloat) {
            let a = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 16 * s), .foregroundColor: NSColor.black])
            bm.textPosition = CGPoint(x: x * s, y: y * s); CTLineDraw(CTLineCreateWithAttributedString(a), bm)
        }
        put("Fig. 2. Montaje experimental del interferometro", 72, 300)
        put("x = y + z", 120, 500); put("(3.14)", 500, 500)
        put("En esta pagina no hay mas texto relevante", 72, 650)
        let img = bm.makeImage()!
        writePDF(url, pages: 1) { ctx, _ in ctx.draw(img, in: CGRect(x: 0, y: 0, width: 612, height: 792)) }
        return url
    }

    // MARK: destinations from the text layer (no OCR or disk index)
    func ref(_ k: RefKind, _ n: String) -> Reference { Reference(kind: k, number: n, range: NSRange(location: 0, length: 0)) }

    @Test func resolvesFromTextLayer() throws {
        let doc = try #require(PDFDocument(url: textPDF()))
        let r = DestinationResolver(document: doc)
        #expect(r.resolve(ref(.equation, "3.14"))?.page == 14)
        #expect(r.resolve(ref(.figure, "2"))?.page == 14)
        #expect(r.resolve(ref(.section, "2.1"))?.page == 14)
        #expect(r.resolve(ref(.equation, "9.99")) == nil)
        #expect(r.resolve(ref(.equation, "9.99")) == nil)          // nil also comes from the cache
        let d = try #require(r.resolve(ref(.equation, "3.14")))
        #expect(d.rect.height > 0 && d.rect.width > 0)
    }

    @Test func scannedPageHasNoDestinations() throws {
        let doc = try #require(PDFDocument(url: scannedPDF()))
        let text = doc.page(at: 0)?.string ?? ""
        #expect(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(RefParser.find(in: text).isEmpty)
        #expect(DestinationResolver(document: doc).resolve(ref(.equation, "3.14")) == nil)
    }
}
