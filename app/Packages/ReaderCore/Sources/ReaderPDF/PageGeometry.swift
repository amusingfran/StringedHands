import Foundation
import PDFKit

extension PageGeometry {
    /// /Rotate rotation normalised to 0, 90, 180 or 270.
    public static func rotation(_ page: PDFPage) -> Int { ((page.rotation % 360) + 360) % 360 }
}
