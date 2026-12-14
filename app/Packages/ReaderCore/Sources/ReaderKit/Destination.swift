import Foundation
import CoreGraphics

public struct Destination: Equatable, Sendable {
    public let page: Int
    /// Region to show, in page coordinates.
    public let rect: CGRect
    public init(page: Int, rect: CGRect) { self.page = page; self.rect = rect }
}

/// Pure geometry of the region to show for a destination (page coordinates).
public enum DestinationGeometry {
    public static func region(_ kind: RefKind, _ b: CGRect, _ cb: CGRect, _ cols: ClosedRange<CGFloat>) -> CGRect {
        var y0: CGFloat, y1: CGFloat
        switch kind {
        case .equation: y0 = b.midY - 45;  y1 = b.midY + 45
        case .figure:   y0 = b.minY - 40;  y1 = b.maxY + 260
        case .section, .chapter, .citation: y0 = b.minY - 150; y1 = b.maxY + 25
        }
        y0 = max(y0, cb.minY); y1 = min(y1, cb.maxY)
        return CGRect(x: cols.lowerBound, y: y0, width: cols.upperBound - cols.lowerBound, height: max(y1 - y0, 20))
    }
}
