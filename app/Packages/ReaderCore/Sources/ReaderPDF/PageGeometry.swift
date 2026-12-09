import Foundation
import PDFKit

extension PageGeometry {
    /// Rotación /Rotate normalizada a 0, 90, 180 o 270.
    public static func rotation(_ page: PDFPage) -> Int { ((page.rotation % 360) + 360) % 360 }
}
