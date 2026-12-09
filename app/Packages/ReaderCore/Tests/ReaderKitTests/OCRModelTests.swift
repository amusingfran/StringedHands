import Testing
import Foundation
import CoreGraphics
import ReaderKit

@Suite struct OCRModelTests {
    func L(_ t: String, x: Double = 72, y: Double, w: Double = 400, h: Double = 10, c: Float = 1) -> OCRLine {
        OCRLine(text: t, rect: CGRect(x: x, y: y, width: w, height: h), confidence: c)
    }

    @Test func codableRoundTrip() throws {
        let p = OCRPage(page: 99, lines: [L("Hola mundo", y: 700, c: 0.5), L("(3.2.1)", x: 400, y: 650, w: 40)])
        let back = try JSONDecoder().decode(OCRPage.self, from: JSONEncoder().encode(p))
        #expect(back == p)
        #expect(back.version == 1)
        #expect(back.lines[0].rect == CGRect(x: 72, y: 700, width: 400, height: 10))
        let json = String(data: try JSONEncoder().encode(p), encoding: .utf8)!
        for k in ["\"version\"", "\"page\"", "\"lines\"", "\"confidence\"", "\"text\""] { #expect(json.contains(k)) }
    }

    @Test func paragraphsSplitByVerticalGapAndJoinHyphenation() {
        // Líneas de 10 pt cada 14 pt; hueco extra antes de la 4.ª
        let ls = [L("El procesa-", y: 700), L("miento de datos es", y: 686), L("lento.", y: 672),
                  L("Otro párrafo aquí", y: 640), L("y continúa.", y: 626)]
        let b = OCRText.blocks(lines: ls.shuffled(), pageRect: nil)
        #expect(b == [.paragraph("El procesamiento de datos es lento."), .paragraph("Otro párrafo aquí y continúa.")])
    }

    @Test func blocksDropPageNumbersAndRunningHeads() {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ls = [L("Quantization of the radiation field", y: 770, w: 200), L("Cuerpo del texto", y: 600), L("140", y: 30, w: 20)]
        #expect(OCRText.blocks(lines: ls, pageRect: page) == [.paragraph("Cuerpo del texto")])
    }

    @Test func matchesAreCaseAndDiacriticInsensitiveWithinALine() {
        let ls = [L("La Teoría Cuántica de la luz", y: 700, w: 280), L("nada aquí", y: 686), L("teoria y TEORÍA", y: 672, w: 150)]
        let m = OCRText.matches(in: ls, query: "teoria")
        #expect(m.map(\.lineIndex) == [0, 2, 2])
        // El rectángulo es la parte proporcional de la línea
        #expect(m[0].rect.minX > 72 && m[0].rect.maxX < 72 + 280)
        #expect(m[1].rect.minX == 72)
        #expect(OCRText.matches(in: ls, query: "  ").isEmpty)
        #expect(OCRText.matches(in: ls, query: "zzz").isEmpty)
    }

    @Test func textInRectUsesIntersectingLinesInReadingOrder() {
        let ls = [L("tres", y: 660), L("uno", y: 700), L("dos", y: 680), L("fuera", y: 500)]
        #expect(OCRText.text(in: CGRect(x: 0, y: 650, width: 612, height: 70), lines: ls) == "uno dos tres")
        #expect(OCRText.text(in: CGRect(x: 0, y: 0, width: 10, height: 10), lines: ls) == "")
        // Un solo renglón tocado de refilón (menos del 30 % de su altura) no cuenta
        #expect(OCRText.lines(intersecting: CGRect(x: 0, y: 709, width: 612, height: 50), in: ls).isEmpty)
    }

    @Test func cacheEvictionDeletesOldestFoldersFirst() {
        let mb = 1024 * 1024
        let t = Date(timeIntervalSince1970: 1_000_000)
        func f(_ n: String, _ size: Int, _ age: Double) -> OCRCachePolicy.Folder { .init(name: n, bytes: size * mb, modified: t.addingTimeInterval(age)) }
        let folders = [f("nuevo", 60, 300), f("viejo", 50, 0), f("medio", 50, 100)]   // 160 MB
        // Bajo el tope: no se borra nada
        #expect(OCRCachePolicy.foldersToDelete(folders, cap: 200 * mb, target: 150 * mb).isEmpty)
        // Sobre el tope (cap 150, objetivo 100): primero el más antiguo hasta bajar del objetivo
        #expect(OCRCachePolicy.foldersToDelete(folders, cap: 150 * mb, target: 100 * mb) == ["viejo", "medio"].prefix(2).map { $0 })
        #expect(OCRCachePolicy.foldersToDelete(folders, cap: 150 * mb, target: 120 * mb) == ["viejo"])
        // El libro abierto se salva el último
        #expect(OCRCachePolicy.foldersToDelete(folders, cap: 150 * mb, target: 60 * mb, keep: "viejo") == ["medio", "nuevo"])
    }

    @Test func memoryLRUKeepsOnlyRecentPages() {
        var lru = OCRMemoryLRU(capacity: 3)
        for p in 1...4 { lru.put(p, [L("p\(p)", y: 100)]) }
        #expect(lru.get(1) == nil)
        #expect(lru.get(2) != nil)                      // 2 pasa a ser la más reciente
        lru.put(5, [])
        #expect(lru.get(3) == nil && lru.get(2) != nil && lru.get(4) != nil && lru.get(5) != nil)
        #expect(lru.order.count == 3)
    }

    @Test func lowConfidenceLinesBecomeCropsWithTheirTag() {
        let ls = [L("Texto antes de la ecuación", y: 700), L("ф1 = a|b) ехр", x: 150, y: 670, w: 200, h: 14, c: 0.3),
                  L("(4.4.6)", x: 430, y: 670, w: 40, h: 12), L("Texto después", y: 640)]
        let b = OCRText.blocks(lines: ls, pageRect: nil)
        #expect(b.count == 3)
        #expect(b[0] == .paragraph("Texto antes de la ecuación") && b[2] == .paragraph("Texto después"))
        guard case let .crop(x, y, w, h) = b[1] else { Issue.record("sin recorte"); return }
        #expect(x < 150 && x + w > 470 && y < 670 && y + h > 684)   // abarca la ecuación y su etiqueta
        // Dos líneas dudosas contiguas → un solo recorte
        let two = [L("a", y: 700, c: 0.4), L("b", y: 684, c: 0.5)]
        #expect(OCRText.blocks(lines: two, pageRect: nil).count == 1)
    }
}

@Suite struct OCRHelperProtocolTests {
    @Test func parsesAndRoundTrips() {
        for m in [OCRHelperMessage.warming, .ready, .start(0), .done(447), .fail(12)] { #expect(OCRHelperMessage.parse(m.line) == m) }
        #expect(OCRHelperMessage.parse("done x") == nil)
        #expect(OCRHelperMessage.parse("") == nil)
        #expect(OCRHelperMessage.parse("start 1 2") == nil)
        #expect(OCRHelperMessage.parse("done 3\n") == .done(3))
    }
    @Test func phaseFollowsMessages() {
        var p = OCRPhase.idle
        p = p.after(.warming); #expect(p == .warming)
        p = p.after(.ready); #expect(p == .idle)
        p = p.after(.start(4)); #expect(p == .recognizing(4))
        p = p.after(.fail(4)); #expect(p == .idle)
    }
    @Test func selectionKeepsPartiallyCoveredLinesOnly() {
        func L(_ t: String, y: Double) -> OCRLine { OCRLine(text: t, rect: CGRect(x: 72, y: y, width: 400, height: 10), confidence: 1) }
        let ls = [L("uno", y: 700), L("dos", y: 686), L("tres", y: 672)]
        // El rectángulo corta por la mitad la 2.ª y roza el 10 % de la 3.ª
        let r = CGRect(x: 100, y: 691, width: 100, height: 25)
        #expect(OCRText.lines(intersecting: r, in: ls).map(\.text) == ["uno", "dos"])
        #expect(OCRText.lines(intersecting: CGRect(x: 100, y: 671, width: 50, height: 2), in: ls).isEmpty)
    }
    @Test func matchesIgnoreCaseAndDiacritics() {
        let ls = [OCRLine(text: "Electrón y ELECTRON", rect: CGRect(x: 0, y: 0, width: 190, height: 10), confidence: 1)]
        #expect(OCRText.matches(in: ls, query: "electron").count == 2)
    }
}
