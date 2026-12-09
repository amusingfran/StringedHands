import Testing
import Foundation
import AppKit
import PDFKit
import ReaderPDF

@Suite struct ExtrasPDFTests {
    @Test func contentRectFindsInk() throws {
        // PDF de una página con un rectángulo negro conocido.
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 500)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil); ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 100, y: 200, width: 150, height: 100)); ctx.endPDFPage(); ctx.closePDF()
        let doc = try #require(PDFDocument(data: data as Data))
        let r = try #require(AutoCrop.contentRect(of: doc.page(at: 0)!))
        #expect(abs(r.minX - 100) < 4 && abs(r.minY - 200) < 4 && abs(r.width - 150) < 6 && abs(r.height - 100) < 6)
        let c = try #require(AutoCrop.compute(doc, padding: 0))
        #expect(c.even.width < 400 && c.even.height < 500)
    }
}

@Suite struct CropBoxTests {
    /// PDF 400×500 con un cuadrado negro en (150,150,20,20) y cropBox desplazada a (100,100,200,200).
    private func makeDoc() -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 500)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil); ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 150, y: 150, width: 20, height: 20)); ctx.endPDFPage(); ctx.closePDF()
        let d = PDFDocument(data: data as Data)!
        d.page(at: 0)!.setBounds(CGRect(x: 100, y: 100, width: 200, height: 200), for: .cropBox)
        return d
    }

    @Test func regionRendererWithOffsetCropBox() throws {
        let page = makeDoc().page(at: 0)!
        // Región en coordenadas de página que contiene el cuadrado: x 140..180, y 140..180.
        let cg = try #require(RegionRenderer.image(page: page, rect: CGRect(x: 140, y: 140, width: 40, height: 40)))
        let s = CGFloat(cg.width) / 40
        let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
        func dark(_ x: CGFloat, _ yFromBottom: CGFloat) -> Bool {
            let row = cg.height - 1 - Int(yFromBottom * s)      // el buffer del contexto tiene la fila 0 arriba
            return px[(row * cg.width + Int(x * s)) * 4] < 60
        }
        #expect(dark(20, 20))        // centro del cuadrado (page 160,160 → región 20,20)
        #expect(!dark(5, 5))
    }

    @Test func contentRectUsesPageCoordsWithOffsetCropBox() throws {
        let page = makeDoc().page(at: 0)!
        let r = try #require(AutoCrop.contentRect(of: page))
        #expect(abs(r.minX - 150) < 4 && abs(r.minY - 150) < 4 && abs(r.width - 20) < 5)
    }
}

@Suite struct RotationPDFTests {
    @Test func contentRectOnRotatedPages() throws {
        for rot in [0, 90, 180, 270] {
            let data = NSMutableData()
            var box = CGRect(x: 0, y: 0, width: 400, height: 500)
            let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
            ctx.beginPDFPage(nil); ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(CGRect(x: 40, y: 60, width: 100, height: 50)); ctx.endPDFPage(); ctx.closePDF()
            let doc = try #require(PDFDocument(data: data as Data))
            let page = doc.page(at: 0)!
            page.rotation = rot
            let r = try #require(AutoCrop.contentRect(of: page))
            #expect(abs(r.minX - 40) < 4 && abs(r.minY - 60) < 4 && abs(r.width - 100) < 6 && abs(r.height - 50) < 6, "rot \(rot): \(r)")
            // El recorte debe mostrar el rectángulo negro, derecho o girado, pero con contenido.
            let cg = try #require(RegionRenderer.image(page: page, rect: CGRect(x: 40, y: 60, width: 100, height: 50)))
            #expect(cg.width > 0)
        }
    }
}
