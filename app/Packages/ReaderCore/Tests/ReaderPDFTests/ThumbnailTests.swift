import Testing
import Foundation
import AppKit
import PDFKit
import ReaderPDF

@Suite struct ThumbnailTests {
    func doc(pages: [(CGFloat, CGFloat)]) throws -> PDFDocument {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("th-\(UUID().uuidString).pdf")
        var first = CGRect(x: 0, y: 0, width: pages[0].0, height: pages[0].1)
        let ctx = CGContext(url as CFURL, mediaBox: &first, nil)!
        for (w, h) in pages {
            var box = CGRect(x: 0, y: 0, width: w, height: h)
            ctx.beginPDFPage([kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
            ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(x: w * 0.25, y: h * 0.25, width: w * 0.5, height: h * 0.5))
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return try #require(PDFDocument(url: url))
    }

    @Test func rendererKeepsAspectRatioForAnyPageShape() throws {
        let d = try doc(pages: [(612, 792), (792, 612), (300, 300), (200, 800)])
        for i in 0..<d.pageCount {
            let page = try #require(d.page(at: i))
            let img = try #require(ThumbnailRenderer.render(page: page, pixelWidth: 256))
            #expect(img.width == 256)
            let want = ThumbnailMath.aspect(of: page)
            #expect(abs(CGFloat(img.height) / CGFloat(img.width) - want) < 0.01, "página \(i)")
        }
        let r = try #require(ThumbnailRenderer.render(page: d.page(at: 0)!, pixelWidth: 128))
        let data = try #require(r.dataProvider?.data as Data?)
        #expect(data.contains { $0 < 40 } && data.contains { $0 > 215 })       // dibuja el rectángulo negro sobre blanco
    }

    @Test func cacheNeverExceedsByteLimitAndEvictsLeastRecentlyUsed() throws {
        let page = try #require(try doc(pages: [(612, 792)]).page(at: 0))
        let img = try #require(ThumbnailRenderer.render(page: page, pixelWidth: 200))
        let each = img.bytesPerRow * img.height
        let cache = ThumbnailCache(byteLimit: each * 3 + 10)
        for p in 0..<3 { cache.set(img, bucket: 224, for: p) }
        _ = cache.entry(for: 0)                                               // 0 pasa a ser el más reciente
        cache.set(img, bucket: 224, for: 3)                                   // expulsa a 1 (el menos reciente)
        #expect(cache.entry(for: 1) == nil && cache.entry(for: 0) != nil && cache.entry(for: 3) != nil)
        for p in 10..<500 { cache.set(img, bucket: 224, for: p) }
        #expect(cache.bytes <= cache.byteLimit && cache.count <= 3)           // 500 miniaturas, techo respetado
        cache.set(img, bucket: 224, for: 7)                                   // reemplazar no duplica el coste
        #expect(cache.bytes <= cache.byteLimit)
    }
}
