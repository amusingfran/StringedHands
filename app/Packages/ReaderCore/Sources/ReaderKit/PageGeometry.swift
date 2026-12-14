import Foundation

/// Pages with /Rotate (90/180/270): `PDFPage.draw(with:to:)` draws the page already rotated, but PDFKit's
/// coordinates (selections, destinations, `convert(_:to:)`) are in UNROTATED page space. These functions convert
/// between the two so OCR, crops and auto-crop land in the right place.
public enum PageGeometry {
    public static func displaySize(_ cb: CGRect, rotation r: Int) -> CGSize {
        (r == 90 || r == 270) ? CGSize(width: cb.height, height: cb.width) : cb.size
    }

    private static func normalized(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Rectangle in page space → drawing space (origin at the box's 0,0, already rotated).
    public static func toDisplay(_ rect: CGRect, cb: CGRect, rotation r: Int) -> CGRect {
        let w = cb.width, h = cb.height
        func f(_ p: CGPoint) -> CGPoint {
            let x = p.x - cb.minX, y = p.y - cb.minY
            switch r {
            case 90: return CGPoint(x: y, y: w - x)
            case 180: return CGPoint(x: w - x, y: h - y)
            case 270: return CGPoint(x: h - y, y: x)
            default: return CGPoint(x: x, y: y)
            }
        }
        return normalized(f(CGPoint(x: rect.minX, y: rect.minY)), f(CGPoint(x: rect.maxX, y: rect.maxY)))
    }

    /// Rectangle in drawing space (origin 0,0) → page space (with the box's origin).
    public static func toPage(_ rect: CGRect, cb: CGRect, rotation r: Int) -> CGRect {
        let w = cb.width, h = cb.height
        func f(_ p: CGPoint) -> CGPoint {
            switch r {
            case 90: return CGPoint(x: cb.minX + w - p.y, y: cb.minY + p.x)
            case 180: return CGPoint(x: cb.minX + w - p.x, y: cb.minY + h - p.y)
            case 270: return CGPoint(x: cb.minX + p.y, y: cb.minY + h - p.x)
            default: return CGPoint(x: cb.minX + p.x, y: cb.minY + p.y)
            }
        }
        return normalized(f(CGPoint(x: rect.minX, y: rect.minY)), f(CGPoint(x: rect.maxX, y: rect.maxY)))
    }
}
