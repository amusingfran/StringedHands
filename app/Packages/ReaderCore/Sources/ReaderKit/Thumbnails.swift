import Foundation
import CoreGraphics

/// Thumbnail geometry: width from the sidebar, page aspect ratio and resolution steps.
public enum ThumbnailMath {
    public static func thumbWidth(containerWidth: CGFloat, padding: CGFloat = 36, minimum: CGFloat = 48, maximum: CGFloat = 420) -> CGFloat {
        min(max(containerWidth - padding, minimum), maximum)
    }

    /// Resolution step in pixels: dragging the sidebar doesn't re-render at every pixel of width.
    public static func bucket(points: CGFloat, scale: CGFloat, step: Int = 32) -> Int {
        let px = Int((points * scale).rounded(.up))
        return max(step, ((px + step - 1) / step) * step)
    }

    public static func rowHeight(aspect: CGFloat, thumbWidth: CGFloat, extra: CGFloat = 34) -> CGFloat { (thumbWidth * aspect).rounded() + extra }
}
