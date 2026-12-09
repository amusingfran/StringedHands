import Foundation
import CoreGraphics
import AppKit
import PDFKit

extension ThumbnailMath {
    /// Alto / ancho de la página tal como se ve (con la rotación aplicada).
    public static func aspect(of page: PDFPage) -> CGFloat {
        let b = page.bounds(for: .cropBox)
        guard b.width > 0, b.height > 0 else { return 11.0 / 8.5 }
        let swapped = page.rotation % 180 != 0
        return swapped ? b.width / b.height : b.height / b.width
    }
}

/// Caché LRU con tope en BYTES (no en número de imágenes): garantiza el techo de RAM de las miniaturas.
public final class ThumbnailCache {
    public struct Entry { public let image: CGImage; public let bucket: Int }
    public let byteLimit: Int
    public private(set) var bytes = 0
    private var entries: [Int: Entry] = [:]
    private var order: [Int] = []          // el último es el más reciente
    public var count: Int { entries.count }

    public init(byteLimit: Int) { self.byteLimit = byteLimit }

    private static func cost(_ i: CGImage) -> Int { i.bytesPerRow * i.height }

    public func entry(for page: Int) -> Entry? {
        guard let e = entries[page] else { return nil }
        order.removeAll { $0 == page }; order.append(page)
        return e
    }

    public func set(_ image: CGImage, bucket: Int, for page: Int) {
        if let old = entries[page] { bytes -= Self.cost(old.image); order.removeAll { $0 == page } }
        entries[page] = Entry(image: image, bucket: bucket); order.append(page); bytes += Self.cost(image)
        while bytes > byteLimit, order.count > 1 {        // siempre conserva la última imagen aunque sola supere el tope
            let victim = order.removeFirst()
            if let e = entries.removeValue(forKey: victim) { bytes -= Self.cost(e.image) }
        }
    }

    public func removeAll() { entries.removeAll(); order.removeAll(); bytes = 0 }
}

public enum ThumbnailRenderer {
    /// Renderiza la página con el ancho en píxeles pedido y la proporción exacta de la página.
    public static func render(page: PDFPage, pixelWidth: Int) -> CGImage? {
        guard pixelWidth > 0 else { return nil }
        let aspect = ThumbnailMath.aspect(of: page)
        let w = pixelWidth, h = max(1, Int((CGFloat(pixelWidth) * aspect).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if page.rotation == 0 {
            let cb = page.bounds(for: .cropBox)
            ctx.scaleBy(x: CGFloat(w) / cb.width, y: CGFloat(h) / cb.height)
            ctx.translateBy(x: -cb.minX, y: -cb.minY)
            page.draw(with: .cropBox, to: ctx)
        } else {
            // Páginas rotadas: PDFKit se encarga de la orientación.
            let img = page.thumbnail(of: NSSize(width: w, height: h), for: .cropBox)
            guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return ctx.makeImage()
    }
}
