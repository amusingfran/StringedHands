import Testing
import Foundation
import CoreGraphics
import ReaderKit

@Suite struct RefTests {
    func parse(_ s: String) -> [String] { RefParser.find(in: s).map { $0.key } }

    @Test func parsesSpanishAndEnglishForms() {
        #expect(parse("según la Ec. (3.14) y") == ["equation:3.14"])
        #expect(parse("de (3.14), se sigue") == ["equation:3.14"])
        #expect(parse("Ecuación 2.7 muestra") == ["equation:2.7"])
        #expect(parse("see Eq. (4-2)") == ["equation:4-2"])
        #expect(parse("como en la Fig. 2 y Figura 3.1") == ["figure:2", "figure:3.1"])
        #expect(parse("Figure 12") == ["figure:12"])
        #expect(parse("en la Sección 2.1. Además") == ["section:2.1"])
        #expect(parse("Sec. 4.2 y §5") == ["section:4.2", "section:5"])
        #expect(parse("ver Cap. 5 o Capítulo 12") == ["chapter:5", "chapter:12"])
    }

    @Test func ignoresNonReferences() {
        #expect(parse("(a) primer caso (iii)").isEmpty)
        #expect(parse("publicado en (2019) por").isEmpty)   // 4 dígitos: no es etiqueta
        #expect(parse("Phys. Rev. (638) y (0)").isEmpty)
    }

    @Test func noOverlapAndRangesCorrect() {
        let t = "Ec. (3.14)"
        let r = RefParser.find(in: t)
        #expect(r.count == 1)                                // "Ec. (3.14)" no se duplica con "(3.14)"
        #expect(r[0].range == NSRange(location: 0, length: 10))
        #expect(RefParser.reference(at: 5, in: r)?.number == "3.14")
        #expect(RefParser.reference(at: 12, in: r) == nil)
    }
}

@Suite struct CitationParserTests {
    func keys(_ s: String) -> [String] { RefParser.find(in: s).filter { $0.kind == .citation }.map(\.number) }

    @Test func numericForms() {
        #expect(keys("como se mostró en [12] y") == ["12"])
        #expect(keys("ver [3, 7] y [3–5]") == ["3", "7", "3", "5"])
        #expect(keys("refs [3-5,9].") == ["3", "5", "9"])
    }

    @Test func numericRangesPointAtEachItem() {
        let t = "ver [3, 7]"
        let r = RefParser.find(in: t)
        #expect(r.count == 2)
        #expect((t as NSString).substring(with: r[0].range) == "3")
        #expect((t as NSString).substring(with: r[1].range) == "7")
        #expect(r[0].key == "citation:3")
    }

    @Test func mathBracketsAreNotCitations() {
        #expect(keys("en el intervalo [0,1] y [0.5, 1]").isEmpty)
        #expect(keys("f[2] + g[3, 4] y a[x]").isEmpty)
        #expect(keys("x_1[2]").isEmpty)
        #expect(keys("[a, b] ∈ [1.5, 2]").isEmpty)
        #expect(keys("texto\n[12] Smith, J. 2019").isEmpty)        // entrada de bibliografía, no cita
    }

    @Test func authorYear() {
        #expect(keys("como (Smith 2019) muestra") == ["Smith|2019"])
        #expect(keys("(Smith et al. 2019)") == ["Smith|2019"])
        #expect(keys("(Smith and Jones, 2019a)") == ["Smith|2019a"])
        #expect(keys("(Smith & Jones 2019; Lee 2020)") == ["Smith|2019", "Lee|2020"])
        #expect(keys("(see Müller, 2001, p. 4)") == ["Müller|2001"])
        #expect(keys("(Smith y Pérez, 2015)") == ["Smith|2015"])
    }

    @Test func narrative() {
        #expect(keys("Smith (2019) demostró") == ["Smith|2019"])
        #expect(keys("Piaget’s (1970) teoría") == ["Piaget|1970"])
        #expect(keys("Smith et al. (2019b) y Lee and Kim (2020)") == ["Smith|2019b", "Lee|2020"])
    }

    @Test func authorYearNegatives() {
        #expect(keys("publicado en (2019) por").isEmpty)
        #expect(keys("(a) caso (iii) y (3.14)").isEmpty)
        #expect(keys("Figure (2019)").isEmpty)
        #expect(keys("(Smith 12345)").isEmpty)
        #expect(keys("(October 2003)").isEmpty)
    }

    @Test func existingKindsUnaffectedAndCodable() throws {
        #expect(RefParser.find(in: "Ec. (3.14) y Fig. 2").map(\.key) == ["equation:3.14", "figure:2"])
        let old = try JSONDecoder().decode(RefKind.self, from: Data("\"equation\"".utf8))
        #expect(old == .equation)
        #expect(RefKind(rawValue: "citation") == .citation)
    }

    @Test func entryHelpers() {
        #expect(CitationParser.startsNumericEntry("[12] A. Smith", number: "12"))
        #expect(CitationParser.startsNumericEntry("12. A. Smith", number: "12"))
        #expect(!CitationParser.startsNumericEntry("112. A. Smith", number: "12"))
        #expect(!CitationParser.startsNumericEntry("12.5 kg", number: "12"))
        #expect(!CitationParser.startsNumericEntry("[21] for the details.", number: "21"))
        #expect(!CitationParser.startsNumericEntry("[21].", number: "21"))
        #expect(CitationParser.startsAnyNumericEntry("[7] x") && CitationParser.startsAnyNumericEntry("7. x"))
        #expect(!CitationParser.startsAnyNumericEntry("7.5 x"))
        #expect(CitationParser.parseKey("Smith|2019a")! == ("Smith", "2019", "a"))
        #expect(CitationParser.parseKey("12") == nil)
        #expect(CitationParser.containsYear("J. Smith, Nature (2019)", year: "2019", suffix: ""))
        #expect(!CitationParser.containsYear("pp 20195", year: "2019", suffix: ""))
        #expect(!CitationParser.containsYear("Smith 2019a", year: "2019", suffix: "b"))
    }
}
