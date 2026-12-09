import Testing
import Foundation
import AppKit
import PDFKit
import ReaderPDF

@Suite struct RefPDFTests {
    // PDF sintético: pág 0 cita, pág 2 define.
    func makeDoc() throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        func draw(_ t: String, _ x: CGFloat, _ y: CGFloat) {
            let a = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 14)])
            ctx.textPosition = CGPoint(x: x, y: y); CTLineDraw(CTLineCreateWithAttributedString(a), ctx)
        }
        let pages: [[(String, CGFloat, CGFloat)]] = [
            [("Segun la Ec. (3.14) y la Fig. 2 en la Seccion 2.1 del Cap. 5", 72, 700)],
            [("relleno", 72, 700), ("definida por Eq. (3.14)", 72, 600)],
            [("x = y + z", 200, 500), ("(3.14)", 520, 500),
             ("Fig. 2. Montaje experimental", 72, 300),
             ("2.1 Preliminares", 72, 150)],
        ]
        for p in pages { ctx.beginPDFPage(nil); p.forEach { draw($0.0, $0.1, $0.2) }; ctx.endPDFPage() }
        ctx.closePDF()
        return try #require(PDFDocument(data: data as Data))
    }

    @Test func resolverFindsDefinitions() throws {
        let doc = try makeDoc()
        let r = DestinationResolver(document: doc)
        let refs = RefParser.find(in: doc.page(at: 0)!.string ?? "")
        func dest(_ key: String) -> Destination? { refs.first { $0.key == key }.flatMap { r.resolve($0) } }
        #expect(dest("equation:3.14")?.page == 2)            // ignora la cita en la pág 0 (no está en el margen)
        #expect(dest("figure:2")?.page == 2)                 // ignora "Fig. 2" de la pág 0 (no empieza línea)
        #expect(dest("section:2.1")?.page == 2)
        #expect(dest("chapter:5") == nil)                    // no existe definición: nil, sin fallar
    }

    @Test func rendererProducesNonBlankImage() throws {
        let doc = try makeDoc()
        let page = try #require(doc.page(at: 2))
        let ref = try #require(RefParser.find(in: "(3.14)").first)
        let d = try #require(DestinationResolver(document: doc).resolve(ref))
        let img = try #require(RegionRenderer.image(page: page, rect: d.rect))
        #expect(img.width > 100 && img.height > 50)
        let data = try #require(img.dataProvider?.data as Data?)
        #expect(data.contains { $0 < 128 })                  // hay píxeles oscuros: texto dibujado
    }

    /// El recorte del popover es un PDF de una página: conserva el texto (vectorial) y mide lo que la región.
    @Test func vectorCropKeepsTextAndSize() throws {
        let doc = try makeDoc()
        let page = try #require(doc.page(at: 2))
        let ref = try #require(RefParser.find(in: "(3.14)").first)
        let d = try #require(DestinationResolver(document: doc).resolve(ref))
        let data = try #require(RegionRenderer.pdfData(page: page, rect: d.rect))
        let clip = try #require(PDFDocument(data: data))
        #expect(clip.pageCount == 1)
        let box = try #require(clip.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(box.width - d.rect.width) < 1 && abs(box.height - d.rect.height) < 1)
        let text = clip.page(at: 0)?.string ?? ""
        #expect(text.contains("3.14"))
        let img = try #require(RegionRenderer.crop(page: page, rect: d.rect))
        #expect(img.representations.contains { $0 is NSPDFImageRep })
        #expect(abs(img.size.width - d.rect.width) < 1)
    }
}

@Suite struct CitationPDFTests {
    /// Pág 0 cita; págs 1-2 con encabezado «References» y entradas (numeradas y autor–año con sangría francesa).
    func makeDoc() throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        func draw(_ t: String, _ x: CGFloat, _ y: CGFloat) {
            let a = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 12)])
            ctx.textPosition = CGPoint(x: x, y: y); CTLineDraw(CTLineCreateWithAttributedString(a), ctx)
        }
        let pages: [[(String, CGFloat, CGFloat)]] = [
            [("Resultados previos [2] y (Smith 2019) coinciden", 72, 700), ("Tambien Lee and Kim (2020b) lo vieron", 72, 680)],
            [("relleno", 72, 700), ("References", 72, 650),
             ("[1] A. Uno, Primer trabajo, 2001.", 72, 620),
             ("[2] B. Dos, Segundo trabajo con un titulo", 72, 600), ("largo que sigue en otra linea, 2005.", 90, 586),
             ("[3] C. Tres, Tercer trabajo, 2010.", 72, 566)],
            [("Smith, J. and Jones, K. (2019) A study of things.", 72, 650), ("Journal of Stuff 12, 1-10.", 90, 636),
             ("Lee, H. and Kim, S. (2020a) Other.", 72, 610), ("Lee, H. and Kim, S. (2020b) Another thing.", 72, 580),
             ("Journal of More 3, 4-9.", 90, 566)],
        ]
        for p in pages { ctx.beginPDFPage(nil); p.forEach { draw($0.0, $0.1, $0.2) }; ctx.endPDFPage() }
        ctx.closePDF()
        return try #require(PDFDocument(data: data as Data))
    }
    func ref(_ n: String) -> Reference { Reference(kind: .citation, number: n, range: NSRange(location: 0, length: 0)) }

    @Test func numericEntryRegionStopsAtNextEntry() throws {
        let r = DestinationResolver(document: try makeDoc())
        let cs = r.detailed(ref("2"), from: 0)
        let c = try #require(cs.first)
        #expect(c.destination.page == 1 && c.strict)
        // Cubre sus dos líneas (y 600 y 586) pero no «[3]» (y 566) ni «[1]» (y 620).
        #expect(c.destination.rect.maxY > 600 && c.destination.rect.minY < 586)
        #expect(c.destination.rect.minY > 568 && c.destination.rect.maxY < 620)
        #expect(r.resolve(ref("99")) == nil)
    }

    @Test func authorYearMatchesSurnameYearAndSuffix() throws {
        let r = DestinationResolver(document: try makeDoc())
        let a = try #require(r.detailed(ref("Smith|2019"), from: 0).first)
        #expect(a.destination.page == 2 && a.strict)
        let b = try #require(r.detailed(ref("Lee|2020b"), from: 0).first)
        #expect(b.destination.page == 2 && b.destination.rect.maxY < 600 && b.destination.rect.minY < 570)
        #expect(r.resolve(ref("Lee|2021")) == nil)
        #expect(r.resolve(ref("Smith|2020")) == nil)
    }
}
