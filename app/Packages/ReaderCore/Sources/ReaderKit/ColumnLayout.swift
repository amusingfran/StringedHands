import Foundation

/// Column detection from a vertical ink profile (pure, no PDFKit).
public enum ColumnLayout {
    /// `ink[i]` = fraction of dark pixels in vertical strip i (0…1), left to right, already limited to the page content.
    /// Returns the column ranges as fractions 0…1 of the profile width: a single one (0…1) if there is no clear central gutter,
    /// or two if there is an empty gutter of at least `minGutter` of the width lying within `centerBand` (e.g. 0.35…0.65).
    public static func columns(ink: [Double], minGutter: Double = 0.012, emptyBelow: Double = 0.004,
                               centerBand: ClosedRange<Double> = 0.35...0.65) -> [ClosedRange<Double>] {
        let n = ink.count
        guard n > 0 else { return [0...1] }
        let nd = Double(n)
        let minRun = max(1, Int((minGutter * nd).rounded(.up)))
        // Consecutive empty runs whose centre falls in the central band; the widest wins.
        var best: (start: Int, end: Int)?
        var i = 0
        while i < n {
            guard ink[i] < emptyBelow else { i += 1; continue }
            var j = i
            while j + 1 < n, ink[j + 1] < emptyBelow { j += 1 }
            let mid = (Double(i) + Double(j + 1)) / 2 / nd
            if j - i + 1 >= minRun, i > 0, j < n - 1, centerBand.contains(mid),
               best == nil || (j - i) > (best!.end - best!.start) { best = (i, j) }
            i = j + 1
        }
        guard let g = best else { return [0...1] }
        // Each column is trimmed to where its ink really starts and ends.
        func trimmed(_ lo: Int, _ hi: Int) -> ClosedRange<Double>? {
            guard lo <= hi, let a = (lo...hi).first(where: { ink[$0] >= emptyBelow }),
                  let b = (lo...hi).last(where: { ink[$0] >= emptyBelow }) else { return nil }
            return (Double(a) / nd)...(Double(b + 1) / nd)
        }
        guard let l = trimmed(0, g.start - 1), let r = trimmed(g.end + 1, n - 1) else { return [0...1] }
        return [l, r]
    }

    /// Column (index) containing the horizontal fraction `x`; the nearest one if it falls in the gutter.
    public static func index(of x: Double, in columns: [ClosedRange<Double>]) -> Int {
        guard !columns.isEmpty else { return 0 }
        if let i = columns.firstIndex(where: { $0.contains(x) }) { return i }
        func dist(_ c: ClosedRange<Double>) -> Double { x < c.lowerBound ? c.lowerBound - x : x - c.upperBound }
        return columns.indices.min { dist(columns[$0]) < dist(columns[$1]) } ?? 0
    }
}
