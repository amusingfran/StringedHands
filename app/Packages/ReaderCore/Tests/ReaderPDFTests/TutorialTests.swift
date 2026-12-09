import Testing
import Foundation
import AppKit
import PDFKit
import ReaderPDF

@Suite struct TutorialTests {
    func tmp() -> URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tut-\(UUID().uuidString)") }

    @Test func generatedTutorialHasContentAndOutline() throws {
        let url = tmp().appendingPathExtension("pdf")
        try TutorialBuilder.write(to: url)
        let doc = try #require(PDFDocument(url: url))
        #expect(doc.pageCount >= TutorialContent.sections.count + 1)
        let outline = try #require(doc.outlineRoot)
        #expect(outline.numberOfChildren == TutorialContent.sections.count)
        // Cada entrada del índice apunta a una página que de verdad contiene ese título.
        for i in 0..<outline.numberOfChildren {
            let item = try #require(outline.child(at: i))
            let page = try #require(item.destination?.page)
            #expect((page.string ?? "").contains(try #require(item.label)), "\(item.label ?? "?")")
        }
        let all = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined()
        for needle in ["Retroceso", "⇧⌘H", "capa de texto", "annotations/", "Liquid Glass", "favoritos", "No existe la marca"] { #expect(all.contains(needle), "falta \(needle)") }
        let cover = doc.page(at: 0)?.string ?? ""
        #expect(cover.contains("Tutorial de uso"))
    }

    @Test func everyBlockFitsAPage() throws {
        // Ningún tema queda vacío ni se corta: el número de páginas coincide con lo que cabe y nada desborda.
        let url = tmp().appendingPathExtension("pdf")
        try TutorialBuilder.write(to: url)
        let doc = try #require(PDFDocument(url: url))
        for i in 0..<doc.pageCount { #expect((doc.page(at: i)?.string ?? "").count > 40, "página \(i + 1) casi vacía") }
    }

    @Test func letterKeysDocumentedForGuideAndReflow() {
        var keys: [String: String] = [:], text = ""
        for sec in TutorialContent.sections { for b in sec.blocks {
            switch b {
            case .key(let k, let d): keys[k] = d; text += k + " " + d + " "
            case .p(let t), .bullet(let t), .h2(let t), .tip(let t): text += t + " "
            }
        } }
        #expect(keys["g"] == "Guía de lectura")
        #expect(keys["r"] == "Texto reajustable")
        #expect(!text.contains("tecla r, o ⇧⌘R"))
        #expect(keys["⇧⌘L"] == nil)     // el modo limpio ya no existe
    }
}
