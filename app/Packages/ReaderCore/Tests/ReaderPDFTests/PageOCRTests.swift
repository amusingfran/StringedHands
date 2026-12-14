import Testing
import Foundation
import PDFKit
@testable import ReaderPDF

@Suite struct PageOCRTests {
    /// One-page PDF with an image (no text layer): a text line drawn and rasterised.
    func scannedPDF() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ocr-\(UUID().uuidString).pdf")
        let w = 612, h = 792
        let ctx = CGContext(data: nil, width: w * 2, height: h * 2, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w * 2, height: h * 2))
        let str = NSAttributedString(string: "The quantum theory of light", attributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
        let line = CTLineCreateWithAttributedString(str)
        ctx.textPosition = CGPoint(x: 120, y: 1100); CTLineDraw(line, ctx)
        let img = ctx.makeImage()!
        var box = CGRect(x: 0, y: 0, width: w, height: h)
        let pdf = CGContext(url as CFURL, mediaBox: &box, nil)!
        pdf.beginPDFPage(nil); pdf.draw(img, in: box); pdf.endPDFPage(); pdf.closePDF()
        return url
    }

    @Test func recognisesCachesAndSkipsTextPages() async throws {
        let url = scannedPDF(); defer { try? FileManager.default.removeItem(at: url) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ocr-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let ocr = PageOCR(url: url, documentID: "doc1", cacheRoot: root)
        #expect(ocr.cachedLines(for: 0) == nil)
        #expect(ocr.isScanned(page: 0))
        let lines = ocr.textBlocking(page: 0)
        let first = try #require(lines.first, "Cold OCR returned no text lines")
        #expect(lines.contains { $0.text.lowercased().contains("quantum") })
        // Disk cache at the documented path, and a new instance reads it without recognising
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("doc1/0.json").path))
        let again = PageOCR(url: url, documentID: "doc1", cacheRoot: root)
        #expect(again.cachedLines(for: 0)?.count == lines.count)
        // Rectangle in page space: inside the box
        let r = first.rect
        #expect(CGRect(x: 0, y: 0, width: 612, height: 792).contains(r))
        #expect(r.minY > 500 && r.minY < 600)       // drawn at y=1100 px of 1584 = 550 pt from the bottom
    }

    @Test func searchWalkFindsAndStops() async throws {
        let url = scannedPDF(); defer { try? FileManager.default.removeItem(at: url) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ocr-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let ocr = PageOCR(url: url, documentID: "doc2", cacheRoot: root)
        let found = await withCheckedContinuation { (c: CheckedContinuation<Int, Never>) in
            var n = 0
            ocr.search(query: "QUANTUM", from: 0, count: 1, progress: { _, _, _ in }, hits: { _, r in n += r.count }, done: { c.resume(returning: n) })
        }
        #expect(found >= 1)
    }

    @MainActor @Test func cancelledColdRequestDoesNotDeliverOrCache() async throws {
        let url = scannedPDF(); defer { try? FileManager.default.removeItem(at: url) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ocr-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let ocr = PageOCR(url: url, documentID: "cancelled", cacheRoot: root)
        var delivered = false
        let request = ocr.textResult(for: 0) { _ in delivered = true }
        request.cancel()
        try await Task.sleep(for: .milliseconds(300))
        #expect(!delivered)
        #expect(ocr.cachedLines(for: 0) == nil)
    }

    @Test func diskCapDeletesOldFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ocr-cap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        for (i, name) in ["a", "b", "c"].enumerated() {
            let d = root.appendingPathComponent(name); try fm.createDirectory(at: d, withIntermediateDirectories: true)
            try Data(count: 1000).write(to: d.appendingPathComponent("0.json"))
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1000 * (i + 1)))], ofItemAtPath: d.path)
        }
        let ocr = PageOCR(url: URL(fileURLWithPath: "/nonexistent.pdf"), documentID: "c", cacheRoot: root, capBytes: 2500, targetBytes: 1500)
        ocr.enforceCap()
        let left = Set(try fm.contentsOfDirectory(atPath: root.path))
        #expect(left == ["c"])
    }

    /// Temporary OCR annotations (`reader-ocr-*`) aren't records: not synced, exported or listed.
    @Test func temporaryOCRAnnotationsAreNeverOurs() throws {
        let url = scannedPDF(); defer { try? FileManager.default.removeItem(at: url) }
        let doc = try #require(PDFDocument(url: url)), page = try #require(doc.page(at: 0))
        let tmp = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .square, withProperties: nil)
        tmp.userName = "reader-ocr-hit"
        page.addAnnotation(tmp)
        #expect(AnnotationRenderer.isOurs(tmp) == nil)            // not a record: lists and the store filter by this
        // sync with real records neither deletes nor duplicates it
        let rec = AnnotationRecord(kind: .highlight, page: 0, boxes: [CGRect(x: 0, y: 0, width: 5, height: 5)], color: RGBA(1, 1, 0, 0.5))
        AnnotationRenderer.sync([rec], into: doc)
        #expect(page.annotations.filter { ($0.userName ?? "").hasPrefix("reader-ocr") }.count == 1)
        // Export starts from the original file, not the interface's document: it doesn't carry the temporary one
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("exp-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: out) }
        try AnnotationExporter.export(source: url, records: [rec], to: out)
        let exported = try #require(PDFDocument(url: out)?.page(at: 0))
        #expect(exported.annotations.allSatisfy { !($0.userName ?? "").hasPrefix("reader-ocr") })
        #expect(exported.annotations.contains { AnnotationRenderer.isOurs($0) == rec.id })
    }
}
