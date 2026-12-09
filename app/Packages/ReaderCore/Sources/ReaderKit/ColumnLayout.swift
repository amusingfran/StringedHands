import Foundation

/// Detección de columnas a partir de un perfil de tinta vertical (puro, sin PDFKit).
public enum ColumnLayout {
    /// `ink[i]` = fracción de píxeles oscuros en la franja vertical i (0…1), de izquierda a derecha, ya limitada al contenido de la página.
    /// Devuelve los rangos de columnas en fracciones 0…1 del ancho del perfil: uno solo (0…1) si no hay canal central claro,
    /// o dos si hay un canal vacío de al menos `minGutter` del ancho situado entre `centerBand` (p. ej. 0.35…0.65).
    public static func columns(ink: [Double], minGutter: Double = 0.012, emptyBelow: Double = 0.004,
                               centerBand: ClosedRange<Double> = 0.35...0.65) -> [ClosedRange<Double>] {
        let n = ink.count
        guard n > 0 else { return [0...1] }
        let nd = Double(n)
        let minRun = max(1, Int((minGutter * nd).rounded(.up)))
        // Tramos vacíos consecutivos cuyo centro cae en la banda central; gana el más ancho.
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
        // Cada columna se recorta a donde de verdad empieza y acaba su tinta.
        func trimmed(_ lo: Int, _ hi: Int) -> ClosedRange<Double>? {
            guard lo <= hi, let a = (lo...hi).first(where: { ink[$0] >= emptyBelow }),
                  let b = (lo...hi).last(where: { ink[$0] >= emptyBelow }) else { return nil }
            return (Double(a) / nd)...(Double(b + 1) / nd)
        }
        guard let l = trimmed(0, g.start - 1), let r = trimmed(g.end + 1, n - 1) else { return [0...1] }
        return [l, r]
    }

    /// Columna (índice) que contiene la fracción horizontal `x`; la más cercana si cae en el canal.
    public static func index(of x: Double, in columns: [ClosedRange<Double>]) -> Int {
        guard !columns.isEmpty else { return 0 }
        if let i = columns.firstIndex(where: { $0.contains(x) }) { return i }
        func dist(_ c: ClosedRange<Double>) -> Double { x < c.lowerBound ? c.lowerBound - x : x - c.upperBound }
        return columns.indices.min { dist(columns[$0]) < dist(columns[$1]) } ?? 0
    }
}
