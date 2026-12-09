import Foundation
import CoreImage
import CoreGraphics

/// Inversión "inteligente": invierte la luminosidad pero conserva el tono (invertir + girar el matiz 180°),
/// así el texto queda claro sobre fondo oscuro y los colores (resaltados, figuras) siguen siendo reconocibles.
public enum DarkPages {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    private static func configured() -> [CIFilter] {
        let invert = CIFilter(name: "CIColorInvert")!
        let hue = CIFilter(name: "CIHueAdjust")!
        hue.setValue(Float.pi, forKey: kCIInputAngleKey)
        let tone = CIFilter(name: "CIColorControls")!       // negro puro cansa: se sube un poco el negro
        tone.setValue(0.008, forKey: kCIInputBrightnessKey)
        tone.setValue(1.0, forKey: kCIInputContrastKey)
        return [invert, hue, tone]
    }

    /// Filtros sin imagen de entrada, para `CALayer.filters` (se aplican en GPU, sin volver a renderizar).
    public static func layerFilters() -> [CIFilter] { configured() }

    /// Para imágenes ya renderizadas (recortes del popover de referencias).
    public static func apply(to image: CGImage) -> CGImage? {
        var ci = CIImage(cgImage: image)
        for f in configured() {
            f.setValue(ci, forKey: kCIInputImageKey)
            guard let out = f.outputImage else { return nil }
            ci = out
        }
        return context.createCGImage(ci, from: CIImage(cgImage: image).extent)
    }
}

/// Filtros por tono: nil para `.normal`. Todos son filtros de capa (GPU, sin volver a renderizar).
public enum PageToneFilters {
    /// Sepia: el blanco pasa a ≈ sRGB (0,96; 0,91; 0,80) y el negro sigue siendo negro; los colores conservan su tono.
    public static let sepiaWhite: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.96, 0.91, 0.80)

    /// Core Image trabaja en RGB lineal: los factores son el blanco sepia (sRGB) pasado a lineal.
    private static func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }

    private static func sepia() -> [CIFilter] {
        let m = CIFilter(name: "CIColorMatrix")!
        m.setValue(CIVector(x: linear(sepiaWhite.r), y: 0, z: 0, w: 0), forKey: "inputRVector")
        m.setValue(CIVector(x: 0, y: linear(sepiaWhite.g), z: 0, w: 0), forKey: "inputGVector")
        m.setValue(CIVector(x: 0, y: 0, z: linear(sepiaWhite.b), w: 0), forKey: "inputBVector")
        m.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
        return [m]
    }

    private static func configured(_ tone: PageTone) -> [CIFilter]? {
        switch tone {
        case .normal: return nil
        case .sepia: return sepia()
        case .dark: return DarkPages.layerFilters()
        }
    }

    public static func layerFilters(_ tone: PageTone) -> [CIFilter]? { configured(tone) }

    public static func apply(_ tone: PageTone, to image: CGImage) -> CGImage? {
        guard let filters = configured(tone) else { return image }
        if tone == .dark { return DarkPages.apply(to: image) }
        var ci = CIImage(cgImage: image)
        for f in filters {
            f.setValue(ci, forKey: kCIInputImageKey)
            guard let out = f.outputImage else { return nil }
            ci = out
        }
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(ci, from: CIImage(cgImage: image).extent)
    }
}
