import Testing
import SwiftUI
@testable import DesignSystem

struct ContrastTests {
    static func luminance(_ c: Color) -> Double {
        let r = c.resolve(in: EnvironmentValues())
        // Resolved components are linear-light sRGB.
        return 0.2126 * Double(r.linearRed) + 0.7152 * Double(r.linearGreen) + 0.0722 * Double(r.linearBlue)
    }
    static func ratio(_ a: Color, _ b: Color) -> Double {
        let (l1, l2) = (luminance(a), luminance(b))
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    @Test(arguments: ThemeID.allCases)
    func textPairsMeetWCAG(id: ThemeID) {
        let t = Theme.theme(for: id)
        // Surfaces text sits on: page background, raised material, sunken (inset) material.
        let inset = t.material.mix(with: .black, by: t.isDark ? 0.42 : 0.13)
        let surfaces = [("background", t.background), ("material", t.material), ("inset", inset)]
        for (sn, s) in surfaces {
            for (name, c) in [("text", t.text), ("secondaryText", t.textSecondary), ("accent", t.accent), ("inTune", t.inTune)] {
                let r = Self.ratio(c, s)
                #expect(r >= 4.5, "\(id.rawValue): \(name) on \(sn) = \(String(format: "%.2f", r))")
            }
        }
    }

    @Test(arguments: ThemeID.allCases)
    func heroMeetsLargeTextRatio(id: ThemeID) {
        let t = Theme.theme(for: id)
        for (name, c) in [("text", t.text), ("inTune", t.inTune), ("noteless", t.textSecondary)] {
            #expect(Self.ratio(c, t.background) >= 3, "\(id.rawValue) hero \(name)")
        }
    }

    @Test(arguments: ThemeID.allCases)
    func ledTokensMeetLargeTextRatio(id: ThemeID) {
        let t = Theme.theme(for: id)
        let inset = t.material.mix(with: .black, by: t.isDark ? 0.42 : 0.13)
        for (sn, s) in [("background", t.background), ("inset", inset)] {
            for (name, c) in [("far", t.ledFar), ("near", t.ledNear), ("in", t.ledIn)] {
                let r = Self.ratio(c, s)
                #expect(r >= 3, "\(id.rawValue): led \(name) on \(sn) = \(String(format: "%.2f", r))")
            }
        }
    }

    @Test func retiredThemeFallsBack() {
        #expect(ThemeID.resolve("arcilla") == .grafito)
        #expect(ThemeID.allCases.count == 4)
        #expect(iconName(for: .grafito) == nil)
        #expect(iconName(for: .tinta) == "AppIcon-Tinta")
    }

    @Test func spokenSolfege() {
        #expect(Spoken.note("F#") == "Fa sostenido")
        #expect(Spoken.note("Bb", octave: 3) == "Si bemol 3")
        #expect(Spoken.note("Sol") == "Sol")
        #expect(Spoken.cents(-3, inTune: false) == "3 cents abajo")
    }

    @Test func firaDigitsAreTabular() {
        DesignSystem.registerFonts()
        let f = Typo.tabular("FiraSans-Bold", 40)
        func width(_ s: String) -> Double {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: f]))
            return CTLineGetTypographicBounds(line, nil, nil, nil)
        }
        #expect(CTFontCopyPostScriptName(f) as String == "FiraSans-Bold")
        #expect(abs(width("1111") - width("0000")) < 0.01)
    }
}
