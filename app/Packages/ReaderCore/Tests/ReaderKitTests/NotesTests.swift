import Testing
import Foundation
import CoreGraphics
@testable import ReaderKit

@Suite struct NotesTests {
    func tmp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString)") }

    @Test func pinStoreRoundTripOrderAndMerge() throws {
        let dir = tmp(); defer { try? FileManager.default.removeItem(at: dir) }
        var a = PinStore(directory: dir, documentID: "d")
        let p1 = Pin(page: 1, rect: CGRect(x: 1, y: 2, width: 3, height: 4), caption: "Eq. (2.5)")
        let p2 = Pin(page: 3, rect: CGRect(x: 0, y: 0, width: 10, height: 10))
        let p3 = Pin(page: 5, rect: CGRect(x: 0, y: 0, width: 10, height: 10))
        a.add(p1); a.add(p2)
        var b = PinStore(directory: dir, documentID: "d")          // otra ventana
        #expect(b.pins == [p1, p2])
        b.add(p3)
        a.rename(id: p2.id, caption: "  Tabla  ")                   // relee: no pisa p3
        #expect(a.pins.map(\.id) == [p1.id, p2.id, p3.id])
        #expect(a.pin(id: p2.id)?.caption == "Tabla")
        a.rename(id: p2.id, caption: "  ")
        #expect(a.pin(id: p2.id)?.caption == nil)
        a.move(from: 2, to: 0)
        #expect(PinStore(directory: dir, documentID: "d").pins.map(\.id) == [p3.id, p1.id, p2.id])
        a.move(from: 0, to: 9)                                       // fuera de rango: sin cambios
        #expect(a.pins.map(\.id) == [p3.id, p1.id, p2.id])
        a.remove(id: p1.id)
        #expect(PinStore(directory: dir, documentID: "d").pins.map(\.id) == [p3.id, p2.id])
        let json = try String(contentsOf: dir.appendingPathComponent("d.json"), encoding: .utf8)
        #expect(json.contains("\"version\" : 1") && json.contains("\"pins\""))
    }

    @Test func notesStoreSummaryAndComments() {
        let dir = tmp(); defer { try? FileManager.default.removeItem(at: dir) }
        var s = NotesStore(directory: dir, documentID: "d")
        #expect(s.notes.summary == "")
        s.setSummary("Hola")
        s.setComment(id: "A", text: "uno"); s.setComment(id: "B", text: "dos")
        var t = NotesStore(directory: dir, documentID: "d")
        #expect(t.notes.summary == "Hola" && t.notes.comments == ["A": "uno", "B": "dos"])
        t.setComment(id: "A", text: "  \n")                          // empty deletes
        s.setSummary("Otro")                                         // relee: conserva el comentario B
        #expect(NotesStore(directory: dir, documentID: "d").notes == DocumentNotes(summary: "Otro", comments: ["B": "dos"]))
        s.appendToSummary("> cita")
        #expect(s.notes.summary == "Otro\n\n> cita")
    }

    @Test func pinSyntaxAndQuote() {
        #expect(NotesSyntax.pinID(inLine: NotesSyntax.pinLine("abc-1")) == "abc-1")
        #expect(NotesSyntax.pinID(inLine: "  ![pin](pin:x)  ") == "x")
        #expect(NotesSyntax.pinID(inLine: "texto ![pin](pin:x)") == nil)
        #expect(NotesSyntax.pinID(inLine: "![pin](pin:)") == nil)
        let q = NotesSyntax.quote(text: "uno\ndos", page: 11, link: "reader://x", bundle: Loc.bundle(lang: "es"))
        #expect(q == "> uno\n> dos\n> — [pág. 12](reader://x)")
        #expect(NotesSyntax.quote(text: "uno", page: 11, link: "l", bundle: Loc.bundle(lang: "en")) == "> uno\n> — [p. 12](l)")
    }

    @Test func exportOrdersAndLinks() {
        let y = RGBA(1, 0.92, 0.2), g = RGBA(0.3, 0.85, 0.35)
        let late = AnnotationRecord(kind: .highlight, page: 4, boxes: [CGRect(x: 10, y: 500, width: 100, height: 12)], color: y)
        let low = AnnotationRecord(kind: .highlight, page: 1, boxes: [CGRect(x: 10, y: 100, width: 100, height: 12)], color: g)
        let high = AnnotationRecord(kind: .highlight, page: 1, boxes: [CGRect(x: 10, y: 600, width: 100, height: 12)], color: y)
        let pin = Pin(id: "P1", page: 2, rect: CGRect(x: 0, y: 0, width: 50, height: 50), caption: "Tabla 1")
        let md = NotesMarkdown.export(title: "Libro", fileURL: "/x/l.pdf", summary: "Resumen\n\n![pin](pin:P1)",
                                      annotations: [late, low, high], comments: [high.id.uuidString: "mi **comentario**"],
                                      pins: [pin], bundle: Loc.bundle(lang: "es")) { r in "texto \(r.page)" }
        #expect(md.hasPrefix("# Libro\n\nResumen"))
        let iHigh = md.range(of: "mi **comentario**")!.lowerBound, iLow = md.range(of: "Verde")!.lowerBound, iLate = md.range(of: "pág. 5")!.lowerBound
        #expect(iHigh < iLow && iLow < iLate)
        #expect(md.contains("reader://open?path=/x/l.pdf&page=2"))
        #expect(md.contains("## Pines") && md.contains("[Tabla 1 · pág. 3](reader://open?path=/x/l.pdf&page=3"))
        #expect(!md.contains("pin:P1"))
    }
}
