import Foundation
import PDFKit
import CoreGraphics

/// Extracts from a page with a text layer its lines (PDFKit) and reflowable blocks (`ReflowBlock`).
/// No OCR or Vision: if the page has no text, there are no blocks.
public enum ReflowExtractor {
    /// Text lines of the page (PDFKit text layer), top to bottom.
    public static func lines(of page: PDFPage) -> [ReflowLine] {
        guard let sel = page.selection(for: page.bounds(for: .cropBox)) else { return [] }
        var out: [ReflowLine] = []
        for part in sel.selectionsByLine() {
            let t = (part.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }
            let b = part.bounds(for: page)
            out.append(ReflowLine(text: t, x: b.minX, y: b.minY, width: b.width, height: b.height))
        }
        // Arriba primero (borde superior mayor); a igual altura, de izquierda a derecha
        return out.sorted { a, b in
            let ta = a.y + a.height, tb = b.y + b.height
            if ta != tb { return ta > tb }
            return a.x < b.x
        }
    }

    /// Blocks of the page in reading order. Empty if the page has no text layer.
    public static func blocks(of page: PDFPage) -> [ReflowBlock] {
        guard RegionRenderer.hasTextLayer(page) else { return [] }
        // Loose page numbers (1 to 4 digits) outside the flow
        // Drop page numbers and headers/footers: short lines in the top 7 % or bottom 5 % of the page.
        let cb = page.bounds(for: .cropBox)
        let all = lines(of: page).filter { l in
            if isPageNumber(l.text) { return false }
            let mid = l.y + l.height / 2
            let inMargin = mid > cb.maxY - 0.07 * cb.height || mid < cb.minY + 0.05 * cb.height
            return !(inMargin && l.text.count < 100)
        }
        let cols = ColumnScan.columns(of: page)
        // Content box: union of the columns; with no columns detected, the crop box
        let content = cols.isEmpty ? cb : cols.dropFirst().reduce(cols[0]) { $0.union($1) }
        let cMin = Double(content.minX), cMax = Double(content.maxX)

        var out: [ReflowBlock]
        if cols.count <= 1 {
            out = ReflowBuilder.blocks(lines: all, columnMinX: cMin, columnMaxX: cMax)
        } else {
            out = []
            // Bands: consecutive runs of full-width lines and runs of columns between them
            var band: [ReflowLine] = []
            var bandIsFull = false
            func flush() {
                guard !band.isEmpty else { return }
                if bandIsFull {
                    out += ReflowBuilder.blocks(lines: band, columnMinX: cMin, columnMaxX: cMax)
                } else {
                    out += columnBlocks(band, columns: cols)
                }
                band = []
            }
            for line in all {
                let full = isFullWidth(line, columns: cols, contentWidth: cMax - cMin)
                if !band.isEmpty, full != bandIsFull { flush() }
                bandIsFull = full
                band.append(line)
            }
            flush()
        }

        // Crops: without ink (blank margins) or too thin, dropped
        return out.filter { block in
            guard case let .crop(x, y, w, h) = block else { return true }
            guard h >= 6 else { return false }
            return hasInk(page: page, rect: CGRect(x: x, y: y, width: w, height: h))
        }
    }

    /// Is there ink in that region? (to discard blank crops)
    public static func hasInk(page: PDFPage, rect: CGRect) -> Bool {
        guard let img = RegionRenderer.image(page: page, rect: rect, maxPixelWidth: 160, maxScale: 1) else { return false }
        let w = img.width, h = img.height
        guard w > 0, h > 0 else { return false }
        // Redraw in 8-bit grey to read the bytes safely, whatever the source format
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = ctx.data else { return false }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = data.assumingMemoryBound(to: UInt8.self)
        var dark = 0
        for i in 0..<(w * h) where px[i] < 200 { dark += 1 }
        return Double(dark) > 0.002 * Double(w * h)
    }

    // MARK: - Auxiliares

    /// Digits only (1 to 4)
    private static func isPageNumber(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...4).contains(t.count) && t.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Full-width line: over 60 % of the content, or noticeably overlapping two columns
    /// (over 20 % of its width in each).
    private static func isFullWidth(_ line: ReflowLine, columns: [CGRect], contentWidth: Double) -> Bool {
        if line.width > 0.6 * contentWidth { return true }
        let overlapping = columns.filter { c in
            let ov = min(line.x + line.width, Double(c.maxX)) - max(line.x, Double(c.minX))
            return ov > 0.2 * line.width
        }
        return overlapping.count >= 2
    }

    /// Distributes the lines of a column band among the columns (by each line's horizontal centre) and
    /// emits each column's blocks from left to right.
    private static func columnBlocks(_ band: [ReflowLine], columns: [CGRect]) -> [ReflowBlock] {
        let sorted = columns.sorted { $0.minX < $1.minX }
        var perColumn = [[ReflowLine]](repeating: [], count: sorted.count)
        for line in band {
            let mx = line.x + line.width / 2
            // Column containing the centre; if none, the nearest
            let idx = sorted.indices.min { a, b in
                distance(mx, sorted[a]) < distance(mx, sorted[b])
            } ?? 0
            perColumn[idx].append(line)
        }
        var out: [ReflowBlock] = []
        for (i, c) in sorted.enumerated() where !perColumn[i].isEmpty {
            out += ReflowBuilder.blocks(lines: perColumn[i], columnMinX: Double(c.minX), columnMaxX: Double(c.maxX))
        }
        return out
    }

    /// Horizontal distance from a point to a rectangle (0 if inside)
    private static func distance(_ x: Double, _ r: CGRect) -> Double {
        if x < Double(r.minX) { return Double(r.minX) - x }
        if x > Double(r.maxX) { return x - Double(r.maxX) }
        return 0
    }
}
