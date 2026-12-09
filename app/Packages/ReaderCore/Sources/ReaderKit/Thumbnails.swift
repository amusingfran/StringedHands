import Foundation
import CoreGraphics

/// Geometría de las miniaturas: ancho según la barra lateral, proporción de la página y escalones de resolución.
public enum ThumbnailMath {
    public static func thumbWidth(containerWidth: CGFloat, padding: CGFloat = 36, minimum: CGFloat = 48, maximum: CGFloat = 420) -> CGFloat {
        min(max(containerWidth - padding, minimum), maximum)
    }

    /// Escalón de resolución en píxeles: al arrastrar la barra no se vuelve a renderizar en cada píxel de ancho.
    public static func bucket(points: CGFloat, scale: CGFloat, step: Int = 32) -> Int {
        let px = Int((points * scale).rounded(.up))
        return max(step, ((px + step - 1) / step) * step)
    }

    public static func rowHeight(aspect: CGFloat, thumbWidth: CGFloat, extra: CGFloat = 34) -> CGFloat { (thumbWidth * aspect).rounded() + extra }
}
