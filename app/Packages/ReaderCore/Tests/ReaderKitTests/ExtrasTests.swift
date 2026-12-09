import Testing
import Foundation
import CoreGraphics
import ReaderKit

@Suite struct ExtrasTests {
    @Test func robustUnionIgnoresOutlier() {
        var rs = (0..<20).map { _ in CGRect(x: 50, y: 60, width: 400, height: 600) }
        rs.append(CGRect(x: 0, y: 0, width: 612, height: 792))      // portada a sangre
        let u = AutoCrop.robustUnion(rs, trim: 0.08)!
        #expect(u == CGRect(x: 50, y: 60, width: 400, height: 600))
    }

    @Test func robustUnionTrimsEightPercentPerEdge() {
        // 50 rectángulos: k = Int(50 * 0.08) = 4 valores extremos descartados por borde
        var rs = (0..<45).map { _ in CGRect(x: 50, y: 60, width: 400, height: 600) }
        rs += (0..<5).map { _ in CGRect(x: 0, y: 0, width: 612, height: 792) }
        #expect(AutoCrop.robustUnion(rs)! == CGRect(x: 0, y: 0, width: 612, height: 792))   // 5 atípicos > 4: el último decide
        rs.removeLast()
        rs.append(CGRect(x: 50, y: 60, width: 400, height: 600))
        #expect(AutoCrop.robustUnion(rs)! == CGRect(x: 50, y: 60, width: 400, height: 600))   // 4 atípicos: se ignoran
    }

    @Test func sessionRoundTrip() {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sess-\(UUID().uuidString)")
        let st = SessionStore(directory: dir, documentID: "abc")
        #expect(st.load() == nil)
        let s = SessionState(page: 7, x: 10, y: 20, scale: 1.5, autoCrop: true)
        st.save(s)
        #expect(st.load() == s)
    }

    @Test func deepLinkRoundTrip() throws {
        let url = try #require(DeepLink.make(path: "/Users/a b/Libro ñ.pdf", page: 11, x: 12, y: 345))
        let p = try #require(DeepLink.parse(url))
        #expect(p.path == "/Users/a b/Libro ñ.pdf")
        #expect(p.location == Location(page: 11, x: 12, y: 345))
    }

    @Test func markdownGroupsByColour() {
        let y = RGBA(1, 0.92, 0.2), g = RGBA(0.3, 0.85, 0.35)
        let rs = [AnnotationRecord(kind: .highlight, page: 4, boxes: [CGRect(x: 10, y: 20, width: 30, height: 10)], color: y),
                  AnnotationRecord(kind: .note, page: 1, boxes: [CGRect(x: 1, y: 2, width: 3, height: 4)], color: g, text: "revisar")]
        let md = AnnotationMarkdown.render(title: "Libro", path: "/x/l.pdf", records: rs, bundle: Loc.bundle(lang: "es")) { _ in "texto" }
        #expect(md.contains("## Amarillo") && md.contains("## Verde"))
        #expect(md.contains("reader://open?path=") && md.contains("[p. 5]") && md.contains("Nota: revisar"))
    }
}

@Suite struct RotationTests {
    @Test func geometryRoundTrip() {
        let cb = CGRect(x: 10, y: 20, width: 300, height: 500)
        let r = CGRect(x: 50, y: 70, width: 40, height: 25)
        for rot in [0, 90, 180, 270] {
            let d = PageGeometry.toDisplay(r, cb: cb, rotation: rot)
            let back = PageGeometry.toPage(d, cb: cb, rotation: rot)
            #expect(abs(back.minX - r.minX) < 1e-6 && abs(back.minY - r.minY) < 1e-6 && abs(back.width - r.width) < 1e-6)
        }
    }
}
