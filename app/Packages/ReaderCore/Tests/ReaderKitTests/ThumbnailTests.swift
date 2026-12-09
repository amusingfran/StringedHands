import Testing
import Foundation
import CoreGraphics
import ReaderKit

@Suite struct ThumbnailMathTests {
    @Test func widthFollowsSidebarWithinLimits() {
        #expect(ThumbnailMath.thumbWidth(containerWidth: 220) == 184)
        #expect(ThumbnailMath.thumbWidth(containerWidth: 300) > ThumbnailMath.thumbWidth(containerWidth: 220))   // crece al ensanchar
        #expect(ThumbnailMath.thumbWidth(containerWidth: 20) == 48)                                             // mínimo
        #expect(ThumbnailMath.thumbWidth(containerWidth: 2000) == 420)                                          // máximo
    }

    @Test func bucketsAreStepsAndMonotonic() {
        #expect(ThumbnailMath.bucket(points: 150, scale: 2) == 320)          // 300 px -> escalón de 32
        #expect(ThumbnailMath.bucket(points: 151, scale: 2) == 320)          // dentro del mismo escalón: no se vuelve a renderizar
        #expect(ThumbnailMath.bucket(points: 161, scale: 2) == 352)
        var last = 0
        for w in stride(from: 50.0, through: 420.0, by: 1.0) {
            let b = ThumbnailMath.bucket(points: w, scale: 2); #expect(b >= last); last = b
        }
        let distinct = Set(stride(from: 50.0, through: 420.0, by: 1.0).map { ThumbnailMath.bucket(points: $0, scale: 2) }).count
        #expect(distinct < 30)                                                // ~370 anchos distintos -> pocas resoluciones
    }
}
