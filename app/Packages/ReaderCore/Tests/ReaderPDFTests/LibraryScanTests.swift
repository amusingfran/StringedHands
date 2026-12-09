import Testing
import Foundation
import CoreGraphics
import ImageIO
import CoreText
@testable import ReaderPDF

@Suite struct LibraryScanTests {
    func tmp() throws -> URL {
        let d = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ls-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); return d
    }
    @discardableResult
    func makePDF(_ url: URL, pages: Int = 3, title: String? = nil, author: String? = nil, w: CGFloat = 200, h: CGFloat = 300) -> URL {
        var box = CGRect(x: 0, y: 0, width: w, height: h)
        var aux: [CFString: Any] = [:]
        if let title { aux[kCGPDFContextTitle] = title }
        if let author { aux[kCGPDFContextAuthor] = author }
        let ctx = CGContext(url as CFURL, mediaBox: &box, aux as CFDictionary)!
        for _ in 0..<pages {
            ctx.beginPDFPage(nil); ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(x: 50, y: 50, width: 100, height: 100)); ctx.endPDFPage()
        }
        ctx.closePDF(); return url
    }

    @Test func scanFiltersAndRecurses() throws {
        let r = try tmp(); defer { try? FileManager.default.removeItem(at: r) }
        let sub = r.appendingPathComponent("a/b", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        makePDF(r.appendingPathComponent("uno.pdf")); makePDF(sub.appendingPathComponent("DOS.PDF"))
        makePDF(r.appendingPathComponent(".oculto.pdf"))
        try Data("x".utf8).write(to: r.appendingPathComponent("nota.txt"))
        let pkg = r.appendingPathComponent("Paquete.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
        makePDF(pkg.appendingPathComponent("dentro.pdf"))
        let found = FolderScanner.scan(r)
        #expect(Set(found.map { $0.url.lastPathComponent }) == ["uno.pdf", "DOS.PDF"])
        #expect(found.allSatisfy { $0.size > 0 && $0.mtime > 0 })
        #expect(FolderScanner.scan(r, limit: 1).count == 1)
    }

    @Test func infoReader() throws {
        let r = try tmp(); defer { try? FileManager.default.removeItem(at: r) }
        let a = makePDF(r.appendingPathComponent("a.pdf"), pages: 4, title: "  Mi libro ", author: "Ana")
        let i = try #require(PDFInfoReader.read(a))
        #expect(i.pageCount == 4 && i.title == "Mi libro" && i.author == "Ana")
        let b = try #require(PDFInfoReader.read(makePDF(r.appendingPathComponent("b.pdf"), pages: 1)))
        #expect(b.pageCount == 1 && b.title == nil && b.author == nil)
        #expect(PDFInfoReader.read(r.appendingPathComponent("no.pdf")) == nil)
    }

    @Test func infoServeAnswersOneLinePerPath() throws {
        let r = try tmp(); defer { try? FileManager.default.removeItem(at: r) }
        let a = makePDF(r.appendingPathComponent("a.pdf"), pages: 3, title: "Uno", author: "Ana")
        var input = [a.path, r.appendingPathComponent("no.pdf").path][...], out: [String] = []
        PDFInfoReader.serve(readLine: { input.popFirst() }, write: { out.append($0) })
        let w = try out.map { try JSONDecoder().decode(PDFInfoReader.Wire.self, from: Data($0.utf8)) }
        #expect(w.count == 2)
        #expect(w[0] == PDFInfoReader.Wire(p: a.path, n: 3, t: "Uno", a: "Ana", s: w[0].s))
        #expect(w[1].n == nil)
    }

    @Test func readBatchTalksToHelperAndToleratesNoHelper() throws {
        let r = try tmp(); defer { try? FileManager.default.removeItem(at: r) }
        let sh = r.appendingPathComponent("fake.sh")
        try "#!/bin/sh\nwhile read p; do case \"$p\" in *bad*) echo \"{\\\"p\\\":\\\"$p\\\"}\";; *) echo \"{\\\"p\\\":\\\"$p\\\",\\\"n\\\":7,\\\"t\\\":\\\"T\\\"}\";; esac; done\n".write(to: sh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sh.path)
        let good = r.appendingPathComponent("good.pdf"), bad = r.appendingPathComponent("bad.pdf")
        let got = PDFInfoReader.readBatch([good, bad], helper: sh)
        #expect(got.count == 2)
        #expect(got[good.path]??.pageCount == 7 && got[good.path]??.title == "T")
        if let b = got[bad.path] { #expect(b == nil) } else { Issue.record("sin respuesta para bad") }
        #expect(PDFInfoReader.readBatch([good], helper: r.appendingPathComponent("nada")).isEmpty)
    }

    @Test func calibreSidecar() throws {
        let r = try tmp(); defer { try? FileManager.default.removeItem(at: r) }
        let p = makePDF(r.appendingPathComponent("x.pdf"))
        #expect(CalibreSidecar.cover(for: p) == nil && CalibreSidecar.opf(for: p) == nil)
        try Data().write(to: r.appendingPathComponent("cover.jpg")); try Data().write(to: r.appendingPathComponent("metadata.opf"))
        #expect(CalibreSidecar.cover(for: p)?.lastPathComponent == "cover.jpg")
        #expect(CalibreSidecar.opf(for: p)?.lastPathComponent == "metadata.opf")
    }

    @MainActor func fetch(_ cr: CoverRenderer, _ pdf: URL, id: String, px: Int) async -> CGImage? {
        await withCheckedContinuation { c in cr.cover(for: pdf, documentID: id, pixelWidth: px) { c.resume(returning: $0) } }
    }

    func writeJPEG(_ img: CGImage, _ url: URL) throws {
        let d = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(d, img, nil); #expect(CGImageDestinationFinalize(d))
    }

    @Test @MainActor func noCalibreCoverMeansNoImage() async throws {
        // Sin cover.jpg no se renderiza la página 1: la interfaz dibuja una tarjeta tipográfica.
        let r = try tmp(); defer { try? FileManager.default.removeItem(at: r) }
        let pdf = makePDF(r.appendingPathComponent("x.pdf"))
        let cr = CoverRenderer(directory: r.appendingPathComponent("covers"))
        #expect(await fetch(cr, pdf, id: "none", px: 120) == nil)
    }

    @Test @MainActor func rendersAndCaches() async throws {
        let r = try tmp(); defer { try? FileManager.default.removeItem(at: r) }
        let pdf = makePDF(r.appendingPathComponent("x.pdf"))
        try writeJPEG(try #require(CoverRenderer.renderFirstPage(pdf, width: 300)), r.appendingPathComponent("cover.jpg"))
        let dir = r.appendingPathComponent("covers")
        let cr = CoverRenderer(directory: dir)
        let img = try #require(await fetch(cr, pdf, id: "abc", px: 120))
        #expect(img.width == 120 && img.height == 180)
        let file = dir.appendingPathComponent("abc-120.jpg")
        #expect(FileManager.default.fileExists(atPath: file.path))
        // Segunda petición: sirve de memoria aunque el disco y el PDF desaparezcan.
        try FileManager.default.removeItem(at: file); try FileManager.default.removeItem(at: pdf)
        try FileManager.default.removeItem(at: r.appendingPathComponent("cover.jpg"))
        #expect(await fetch(cr, pdf, id: "abc", px: 120)?.width == 120)
        // Tras purge, sin disco ni PDF no hay portada.
        cr.purge()
        #expect(await fetch(cr, pdf, id: "abc", px: 120) == nil)
    }

    @Test @MainActor func calibreCoverIsDownscaled() async throws {
        let r = try tmp(); defer { try? FileManager.default.removeItem(at: r) }
        let pdf = makePDF(r.appendingPathComponent("x.pdf"))
        let big = try #require(CoverRenderer.renderFirstPage(pdf, width: 400))
        let jpg = r.appendingPathComponent("cover.jpg")
        let d = try #require(CGImageDestinationCreateWithURL(jpg as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(d, big, nil); #expect(CGImageDestinationFinalize(d))
        let cr = CoverRenderer(directory: r.appendingPathComponent("covers"))
        let img = try #require(await fetch(cr, pdf, id: "cal", px: 100))
        #expect(img.width == 100)
    }

    @Test @MainActor func cancelSuppressesCompletion() async throws {
        let r = try tmp(); defer { try? FileManager.default.removeItem(at: r) }
        let pdf = makePDF(r.appendingPathComponent("x.pdf"))
        let cr = CoverRenderer(directory: r.appendingPathComponent("covers"))
        var called = false
        let req = cr.cover(for: pdf, documentID: "z", pixelWidth: 100) { _ in called = true }
        req.cancel()
        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(!called)
    }

    @Test func diskCapDeletesOldest() throws {
        let r = try tmp(); defer { try? FileManager.default.removeItem(at: r) }
        for i in 0..<5 {
            let u = r.appendingPathComponent("f\(i).jpg"); try Data(count: 1000).write(to: u)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(i))], ofItemAtPath: u.path)
        }
        CoverRenderer.enforceDiskCap(r, high: 4000, low: 2500)
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: r.path))
        #expect(left.count <= 3 && !left.contains("f0.jpg"))
    }

    // MARK: escaneados (sin capa de texto)
    func makeScanLike(_ url: URL, text: Bool) {
        var box = CGRect(x: 0, y: 0, width: 200, height: 300)
        let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
        let cs = CGColorSpaceCreateDeviceGray()
        let bm = CGContext(data: nil, width: 20, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        bm.setFillColor(gray: 0.5, alpha: 1); bm.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        let img = bm.makeImage()!
        for _ in 0..<4 {
            ctx.beginPDFPage(nil)
            if text {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Hola mundo", attributes: [.font: CTFontCreateWithName("Helvetica" as CFString, 14, nil)]))
                ctx.textPosition = CGPoint(x: 20, y: 150); CTLineDraw(line, ctx)
            } else { ctx.draw(img, in: CGRect(x: 0, y: 0, width: 200, height: 300)) }
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    @Test func scannedDetection() throws {
        let r = try tmp(); defer { try? FileManager.default.removeItem(at: r) }
        makeScanLike(r.appendingPathComponent("scan.pdf"), text: false)
        makeScanLike(r.appendingPathComponent("text.pdf"), text: true)
        #expect(try #require(PDFInfoReader.readFull(r.appendingPathComponent("scan.pdf"))).scanned == true)
        #expect(try #require(PDFInfoReader.readFull(r.appendingPathComponent("text.pdf"))).scanned == false)
        // Solo dibujos vectoriales (sin fuentes ni imágenes): no hay datos.
        #expect(try #require(PDFInfoReader.readFull(makePDF(r.appendingPathComponent("v.pdf")))).scanned == nil)
    }
}
