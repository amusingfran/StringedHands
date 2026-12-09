import Testing
import Foundation
import CoreGraphics
import ReaderPDF

@Suite struct DarkPagesTests {
    func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGImage {
        let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: r, green: g, blue: b, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return ctx.makeImage()!
    }
    func pixel(_ img: CGImage) -> (r: Int, g: Int, b: Int) {
        let d = img.dataProvider!.data! as Data
        return (Int(d[0]), Int(d[1]), Int(d[2]))
    }

    @Test func whitePageBecomesDarkAndBlackTextBecomesLight() throws {
        let w = pixel(try #require(DarkPages.apply(to: solid(1, 1, 1))))
        let k = pixel(try #require(DarkPages.apply(to: solid(0, 0, 0))))
        #expect(w.r < 60 && w.g < 60 && w.b < 60, "blanco -> \(w)")
        #expect(k.r > 190 && k.g > 190 && k.b > 190)
    }

    @Test func hueIsPreserved() throws {
        let y = pixel(try #require(DarkPages.apply(to: solid(1, 0.9, 0))))     // amarillo (resaltado)
        #expect(y.r > y.b + 40 && y.g > y.b + 40)                              // sigue siendo amarillento
    }
}

@Suite struct PageToneFilterTests {
    let h = DarkPagesTests()
    @Test func sepiaTintsWhiteAndKeepsBlack() throws {
        #expect(PageToneFilters.layerFilters(.normal) == nil)
        #expect(PageToneFilters.layerFilters(.sepia)?.isEmpty == false)
        let w = h.pixel(try #require(PageToneFilters.apply(.sepia, to: h.solid(1, 1, 1))))
        let k = h.pixel(try #require(PageToneFilters.apply(.sepia, to: h.solid(0, 0, 0))))
        #expect(abs(w.r - 245) <= 6 && abs(w.g - 232) <= 6 && abs(w.b - 204) <= 6, "blanco -> \(w)")
        #expect(k.r < 8 && k.g < 8 && k.b < 8)
    }
}
