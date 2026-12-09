import Testing
import Foundation
import ReaderKit

@Suite struct ColumnLayoutTests {
    /// Perfil de 200 franjas: tinta (0.3) en los rangos dados, vacío fuera.
    func profile(_ inked: [Range<Int>], n: Int = 200, level: Double = 0.3) -> [Double] {
        var p = [Double](repeating: 0, count: n)
        for r in inked { for i in r { p[i] = level } }
        return p
    }

    @Test func singleColumn() {
        let c = ColumnLayout.columns(ink: profile([20..<180]))
        #expect(c.count == 1 && c[0] == 0...1)
    }

    @Test func twoColumnsCentredGutter() {
        let c = ColumnLayout.columns(ink: profile([10..<95, 105..<190]))
        #expect(c.count == 2)
        #expect(abs(c[0].lowerBound - 0.05) < 0.001 && abs(c[0].upperBound - 0.475) < 0.001)
        #expect(abs(c[1].lowerBound - 0.525) < 0.001 && abs(c[1].upperBound - 0.95) < 0.001)
    }

    @Test func offCentreGutterInsideBand() {
        let c = ColumnLayout.columns(ink: profile([10..<80, 90..<190]))     // canal en 0.40…0.45
        #expect(c.count == 2)
    }

    @Test func gutterOutsideBandIsOneColumn() {
        let c = ColumnLayout.columns(ink: profile([10..<40, 55..<190]))     // canal en 0.20…0.275: es una sangría, no columnas
        #expect(c.count == 1)
    }

    @Test func noisyGutterBelowThresholdStillSplits() {
        var p = profile([10..<95, 105..<190])
        for i in 95..<105 { p[i] = 0.002 }                                    // polvo bajo el umbral
        #expect(ColumnLayout.columns(ink: p).count == 2)
        for i in 95..<105 { p[i] = 0.05 }                                     // texto real en medio: no hay canal
        #expect(ColumnLayout.columns(ink: p).count == 1)
    }

    @Test func narrowGutterIgnored() {
        #expect(ColumnLayout.columns(ink: profile([10..<99, 101..<190])).count == 1)   // 1 % < 1,2 %
    }

    @Test func emptyProfile() {
        #expect(ColumnLayout.columns(ink: []) == [0...1])
        #expect(ColumnLayout.columns(ink: [Double](repeating: 0, count: 100)).count == 1)
    }

    @Test func indexOfX() {
        let cols: [ClosedRange<Double>] = [0.05...0.475, 0.525...0.95]
        #expect(ColumnLayout.index(of: 0.2, in: cols) == 0)
        #expect(ColumnLayout.index(of: 0.8, in: cols) == 1)
        #expect(ColumnLayout.index(of: 0.49, in: cols) == 0)      // en el canal: la más cercana
        #expect(ColumnLayout.index(of: 0.51, in: cols) == 1)
        #expect(ColumnLayout.index(of: 0.3, in: [0...1]) == 0)
    }
}
