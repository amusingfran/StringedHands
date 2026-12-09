import Foundation
import PDFKit

extension AutoCrop {
    /// Rectángulo (coords de página) con "tinta" en la página, o nil si está en blanco.
    public static func contentRect(of page: PDFPage, sampleWidth: CGFloat = 200) -> CGRect? {
        let cb = page.bounds(for: .cropBox)
        guard cb.width > 1, cb.height > 1 else { return nil }
        let rot = PageGeometry.rotation(page), ds = PageGeometry.displaySize(cb, rotation: rot)
        let s = sampleWidth / ds.width
        let w = Int(ceil(ds.width * s)), h = Int(ceil(ds.height * s))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: s, y: s)
        page.draw(with: .cropBox, to: ctx)
        guard let data = ctx.data else { return nil }
        let px = data.assumingMemoryBound(to: UInt8.self)
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h {
            let row = px + y * w
            for x in 0..<w where row[x] < 235 {
                if x < minX { minX = x }; if x > maxX { maxX = x }
                if y < minY { minY = y }; if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        // La fila 0 de la memoria es la superior; la página tiene el origen abajo. draw(with: .cropBox) ya
        // traslada el origen de la caja a (0,0).
        let bottom = h - 1 - maxY
        let d = CGRect(x: CGFloat(minX) / s, y: CGFloat(bottom) / s,
                       width: CGFloat(maxX - minX + 1) / s, height: CGFloat(maxY - minY + 1) / s)
        return PageGeometry.toPage(d, cb: cb, rotation: rot)
    }

    /// Calcula el recorte del documento muestreando ≤ `samples` páginas. `padding` en puntos.
    public static func compute(_ doc: PDFDocument, samples: Int = 40, padding: CGFloat = 8,
                               shouldCancel: () -> Bool = { false }) -> Result? {
        let n = doc.pageCount
        guard n > 0 else { return nil }
        let step = max(1, n / samples)
        var even: [CGRect] = [], odd: [CGRect] = []
        var i = 0
        while i < n {
            if shouldCancel() { return nil }
            if let p = doc.page(at: i), let r = contentRect(of: p) { if i % 2 == 0 { even.append(r) } else { odd.append(r) } }
            i += step
        }
        // Con paso par solo se verían páginas de una paridad: se completa muestreando también la contigua.
        if step % 2 == 0 {
            var j = 1
            while j < n {
                if shouldCancel() { return nil }
                if let p = doc.page(at: j), let r = contentRect(of: p) { if j % 2 == 0 { even.append(r) } else { odd.append(r) } }
                j += step
            }
        }
        guard let e = robustUnion(even.isEmpty ? odd : even), let o = robustUnion(odd.isEmpty ? even : odd) else { return nil }
        let pad = { (r: CGRect) in r.insetBy(dx: -padding, dy: -padding) }
        return Result(even: pad(e), odd: pad(o))
    }
}

