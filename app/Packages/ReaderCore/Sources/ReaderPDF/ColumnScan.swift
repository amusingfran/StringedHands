import Foundation
import PDFKit

/// Columns of a page by pixels (also works with scans): a small grey bitmap, vertical ink profile
/// over the central 70 % of the content (ignores full-width titles, headers and footers) and `ColumnLayout`.
public enum ColumnScan {
    /// Column rectangles in page coordinates (unrotated), inside the crop box and with the content height.
    /// Empty if the page is blank; a single rectangle if there aren't two columns.
    public static func columns(of page: PDFPage, sampleWidth: CGFloat = 300) -> [CGRect] {
        let cb = page.bounds(for: .cropBox)
        guard cb.width > 1, cb.height > 1 else { return [] }
        let rot = PageGeometry.rotation(page), ds = PageGeometry.displaySize(cb, rotation: rot)
        let s = sampleWidth / ds.width
        let w = Int(ceil(ds.width * s)), h = Int(ceil(ds.height * s))
        guard w > 2, h > 2, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: s, y: s)
        page.draw(with: .cropBox, to: ctx)
        guard let data = ctx.data else { return [] }
        let px = data.assumingMemoryBound(to: UInt8.self)
        // Contenido (fila 0 = arriba).
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h {
            let row = px + y * w
            for x in 0..<w where row[x] < 235 {
                if x < minX { minX = x }; if x > maxX { maxX = x }
                if y < minY { minY = y }; if y > maxY { maxY = y }
            }
        }
        guard maxX > minX, maxY >= minY else { return [] }
        let cw = maxX - minX + 1, ch = maxY - minY + 1
        let y0 = minY + Int(Double(ch) * 0.15), y1 = max(y0 + 1, minY + Int(Double(ch) * 0.85))
        var ink = [Double](repeating: 0, count: cw)
        for y in y0..<min(y1, h) {
            let row = px + y * w
            for i in 0..<cw where row[minX + i] < 200 { ink[i] += 1 }
        }
        let rows = Double(max(1, min(y1, h) - y0))
        let cols = ColumnLayout.columns(ink: ink.map { $0 / rows })
        let top = h - 1 - maxY                                   // origin at the bottom, like the page
        return cols.map { c in
            let x = (CGFloat(minX) + CGFloat(c.lowerBound) * CGFloat(cw)) / s
            let wd = CGFloat(c.upperBound - c.lowerBound) * CGFloat(cw) / s
            let d = CGRect(x: x, y: CGFloat(top) / s, width: wd, height: CGFloat(ch) / s)
            return PageGeometry.toPage(d, cb: cb, rotation: rot).intersection(cb)
        }
    }
}
