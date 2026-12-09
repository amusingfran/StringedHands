import Testing
import Foundation
@testable import ReaderKit

@Suite struct EquationTagsTests {
    @Test func normalizes() {
        #expect(EquationTags.normalize("( 1 . 10 )") == "1.10")
        #expect(EquationTags.normalize("(1–10)") == "1-10")
        #expect(EquationTags.normalize("(1—10)") == "1-10")
        #expect(EquationTags.normalize("(1.10a)") == "1.10a")
        #expect(EquationTags.normalize("(7)") == "7")
    }
    @Test func rejectsNonTags() {
        #expect(EquationTags.normalize("1.10") == nil)
        #expect(EquationTags.normalize("(abc)") == nil)
        #expect(EquationTags.normalize("()") == nil)
        #expect(EquationTags.normalize("(1.)") == nil)
        #expect(EquationTags.normalize("(see 1.10)") == nil)
    }
    @Test func jsonRoundTrip() throws {
        let f = EquationIndexFile(pageCount: 9, tags: ["1.10": [.init(page: 3, x: 500, y: 400, w: 30, h: 12)]],
                                  lenient: ["1.10": [.init(page: 5, x: 1, y: 2, w: 3, h: 4)]])
        let d = try JSONEncoder().encode(f)
        #expect(try JSONDecoder().decode(EquationIndexFile.self, from: d) == f)
        let old = #"{"version":1,"pageCount":2,"tags":{}}"#.data(using: .utf8)!
        #expect(try JSONDecoder().decode(EquationIndexFile.self, from: old).lenient == nil)
    }
}
