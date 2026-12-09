import Foundation

/// Etiquetas de ecuación "(1.10)": normalización y formato del índice en disco (lógica pura, sin PDFKit).
public enum EquationTags {
    private static let re = try! NSRegularExpression(pattern: #"^\d{1,4}(?:[.\-]\d{1,4}){0,2}[a-z]?$"#)

    /// "( 1 . 10 )", "(1–10)", "(1.10a)" -> "1.10", "1-10", "1.10a". Guion largo/medio -> "-", sin espacios.
    /// nil si no es una etiqueta entre paréntesis.
    public static func normalize(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("("), t.hasSuffix(")"), t.count >= 3 else { return nil }
        var body = ""
        for ch in t.dropFirst().dropLast() {
            if ch.isWhitespace { continue }
            body.append("–—‒−".contains(ch) ? "-" : ch)
        }
        guard !body.isEmpty, re.firstMatch(in: body, range: NSRange(location: 0, length: (body as NSString).length)) != nil else { return nil }
        return body
    }
}

/// Índice de etiquetas de ecuación de un documento (caché en disco, reconstruible).
public struct EquationIndexFile: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var page: Int            // 0-based
        public var x, y, w, h: Double   // espacio de página
        public init(page: Int, x: Double, y: Double, w: Double, h: Double) { self.page = page; self.x = x; self.y = y; self.w = w; self.h = h }
    }
    /// 2: todas las apariciones entre paréntesis (hasta 60 por etiqueta), no solo 12.
    public static let currentVersion = 2
    public var version: Int = EquationIndexFile.currentVersion
    public var pageCount: Int
    /// Etiquetas que cumplen la regla de ecuación (margen derecho / sin prosa).
    public var tags: [String: [Entry]]
    /// Otras apariciones del texto (menciones en prosa); acotadas por etiqueta. Opcional por compatibilidad.
    public var lenient: [String: [Entry]]? = nil
    public init(pageCount: Int, tags: [String: [Entry]], lenient: [String: [Entry]]? = nil) {
        self.pageCount = pageCount; self.tags = tags; self.lenient = lenient
    }
}
