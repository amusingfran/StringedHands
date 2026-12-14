import Foundation

/// Equation labels "(1.10)": normalisation and format of the on-disk index (pure logic, no PDFKit).
public enum EquationTags {
    private static let re = try! NSRegularExpression(pattern: #"^\d{1,4}(?:[.\-]\d{1,4}){0,2}[a-z]?$"#)

    /// "( 1 . 10 )", "(1–10)", "(1.10a)" -> "1.10", "1-10", "1.10a". Guion largo/medio -> "-", sin espacios.
    /// nil if it isn't a label in parentheses.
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

/// Index of a document's equation labels (disk cache, rebuildable).
public struct EquationIndexFile: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var page: Int            // 0-based
        public var x, y, w, h: Double   // page space
        public init(page: Int, x: Double, y: Double, w: Double, h: Double) { self.page = page; self.x = x; self.y = y; self.w = w; self.h = h }
    }
    /// 2: every occurrence in parentheses (up to 60 per label), not just 12.
    public static let currentVersion = 2
    public var version: Int = EquationIndexFile.currentVersion
    public var pageCount: Int
    /// Labels that meet the equation rule (right margin / no prose).
    public var tags: [String: [Entry]]
    /// Other occurrences of the text (mentions in prose); capped per label. Optional for compatibility.
    public var lenient: [String: [Entry]]? = nil
    public init(pageCount: Int, tags: [String: [Entry]], lenient: [String: [Entry]]? = nil) {
        self.pageCount = pageCount; self.tags = tags; self.lenient = lenient
    }
}
