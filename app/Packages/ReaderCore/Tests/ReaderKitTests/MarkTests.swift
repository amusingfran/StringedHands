import Testing
import Foundation
import ReaderKit

@Suite struct MarkTests {
    func tmpDir() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("marks-\(UUID().uuidString)")
    }

    @Test func persistsAcrossInstances() {
        let dir = tmpDir()
        var s = MarkStore(directory: dir, documentID: "abc")
        let r1 = s.set("a", Location(page: 4, x: 10, y: 20))
        let r2 = s.set("Z", Location(page: 9))
        #expect(r1 && r2)
        let s2 = MarkStore(directory: dir, documentID: "abc")
        #expect(s2["a"] == Location(page: 4, x: 10, y: 20))
        #expect(s2["Z"] == Location(page: 9))
        #expect(MarkStore(directory: dir, documentID: "otro")["a"] == nil)
    }

    @Test func rejectsInvalidKeysAndOverwrites() {
        var s = MarkStore(directory: tmpDir(), documentID: "x")
        let bad = [s.set("1", Location(page: 0)), s.set("ab", Location(page: 0)), s.set("", Location(page: 0))]
        #expect(bad == [false, false, false])
        s.set("a", Location(page: 1)); s.set("a", Location(page: 2))
        #expect(s["a"]?.page == 2)
    }

    @Test func twoWindowsShareMarksWithoutClobbering() {
        let dir = tmpDir()
        var a = MarkStore(directory: dir, documentID: "doc")      // ventana 1
        var b = MarkStore(directory: dir, documentID: "doc")      // ventana 2, abierta antes de que 1 escriba
        a.set("a", Location(page: 1))
        b.set("b", Location(page: 2))                             // no debe borrar "a"
        a.refresh()
        #expect(a["a"]?.page == 1 && a["b"]?.page == 2)
        #expect(MarkStore(directory: dir, documentID: "doc").marks.count == 2)
    }

    @Test func documentIDDependsOnContentNotPath() throws {
        let d = tmpDir(); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let a = d.appendingPathComponent("a.pdf"), b = d.appendingPathComponent("b.pdf"), c = d.appendingPathComponent("c.pdf")
        let body = Data((0..<200_000).map { UInt8($0 % 251) })
        try body.write(to: a); try body.write(to: b)
        try (body + Data([1])).write(to: c)
        #expect(DocumentID.hash(of: a) == DocumentID.hash(of: b))
        #expect(DocumentID.hash(of: a) != DocumentID.hash(of: c))
        #expect(DocumentID.hash(of: d.appendingPathComponent("nope")) == nil)
    }
}
