import Foundation

/// A text line of the page, in page coordinates (points, origin bottom-left; `y` is the bottom edge).
public struct ReflowLine: Equatable, Sendable {
    public var text: String
    public var x: Double, y: Double, width: Double, height: Double

    public init(text: String, x: Double, y: Double, width: Double, height: Double) {
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Bloque del texto reajustable.
public enum ReflowBlock: Equatable, Sendable {
    case heading(String)
    case paragraph(String)
    /// Region of the page shown as a crop (equation or figure), in page coordinates.
    case crop(x: Double, y: Double, width: Double, height: Double)
}

public enum ReflowBuilder {
    /// Regexes compiled once: equation label at the end of the line, and numbered heading.
    private static let equationTag = try! Regex(#"\(\d+(?:\.\d+)*[a-z]?\)$"#)
    private static let numberedHeading = try! Regex(#"^\d+(?:\.\d+)*\.?\s+\p{Lu}"#)

    /// Soft hyphens depending on the font: U+00AD, and U+0002 / U+FFFE (markers some fonts leave in the text layer).
    public static let softHyphens: Set<Character> = ["\u{00AD}", "\u{0002}", "\u{FFFE}"]

    /// Soft hyphens left inside a string (not at line end): between two letters they're invisible (removed);
    /// anywhere else they show as "-".
    public static func cleanSoftHyphens(_ s: String) -> String {
        guard s.contains(where: softHyphens.contains) else { return s }
        let chars = Array(s)
        var out = ""
        for (i, c) in chars.enumerated() {
            guard softHyphens.contains(c) else { out.append(c); continue }
            let before = i > 0 && chars[i - 1].isLetter
            let after = i + 1 < chars.count && chars[i + 1].isLetter
            if !(before && after) { out.append("-") }
        }
        return out
    }

    /// Joins the lines of a paragraph: if a line ends in a soft hyphen (U+00AD, U+0002, U+FFFE) it is removed and the word
    /// continues on the next line without a space; if it ends in "-" and the next starts lowercase, the same; otherwise, join
    /// con un espacio. Colapsa espacios repetidos y recorta extremos.
    public static func joinLines(_ texts: [String]) -> String {
        var result = ""
        var glue = false                       // the previous line ended in a soft hyphen: the next one is attached
        for raw in texts {
            var piece = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if piece.isEmpty { continue }
            let soft = piece.last.map(softHyphens.contains) ?? false
            if soft { piece.removeLast() }
            piece = cleanSoftHyphens(piece)
            if result.isEmpty {
                result = piece
            } else if glue {
                result += piece
            } else if result.hasSuffix("-"), let first = piece.first, first.isLowercase {
                // End-of-line hyphen: removed, and the word continues without a space
                result.removeLast()
                result += piece
            } else {
                result += " " + piece
            }
            glue = soft
        }
        return result.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Median line height (0 if there are no lines).
    public static func bodyHeight(_ lines: [ReflowLine]) -> Double {
        let heights = lines.map(\.height).sorted()
        guard !heights.isEmpty else { return 0 }
        let mid = heights.count / 2
        if heights.count % 2 == 1 { return heights[mid] }
        return (heights[mid - 1] + heights[mid]) / 2
    }

    /// Is the line display math (a standalone equation) rather than prose?
    public static func isDisplayMath(_ line: ReflowLine, columnMinX: Double, columnMaxX: Double) -> Bool {
        let t = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = t.split(whereSeparator: { $0.isWhitespace })
        let alphabetic = words.filter(isAlphabeticWord).count
        // (a) Equation label at the end, with almost no prose
        if t.contains(equationTag), alphabetic <= 3 { return true }
        // (b) Indented on both sides and not clearly prose. Symbols like "=" aren't required: many math fonts
        // encode them as other letters in the text layer. When in doubt, prefer a crop: an extra
        // crop looks the same as the page; an equation treated as text comes out unreadable.
        let w = columnMaxX - columnMinX
        let indentedLeft = line.x >= columnMinX + 0.08 * w
        let indentedRight = line.x + line.width <= columnMaxX - 0.08 * w
        let clearlyProse = alphabetic >= 4 && alphabetic * 5 >= words.count * 4
        return indentedLeft && indentedRight && !clearlyProse
    }

    /// Is the line a heading?
    public static func isHeading(_ line: ReflowLine, bodyHeight: Double) -> Bool {
        let t = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count < 90, !t.hasSuffix("."), !t.hasSuffix(",") else { return false }
        // A heading has words: leftover symbols ("ˇˇˇˇ") aren't
        guard t.split(whereSeparator: { $0.isWhitespace }).contains(where: isAlphabeticWord) else { return false }
        // With a body height of 0 (no reliable data) the height comparison says nothing
        if bodyHeight > 0, line.height >= 1.15 * bodyHeight { return true }
        return t.count < 70 && t.contains(numberedHeading)
    }

    /// Turns the lines of ONE column (sorted top to bottom, i.e. decreasing `y`) into blocks.
    public static func blocks(lines: [ReflowLine], columnMinX: Double, columnMaxX: Double) -> [ReflowBlock] {
        // Empty lines: ignored completely (also for the body height)
        let content = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let h = bodyHeight(content)
        let w = columnMaxX - columnMinX

        var out: [ReflowBlock] = []
        var para: [String] = []          // texts of the open paragraph
        var math: [ReflowLine] = []      // grupo de ecuaciones abierto
        var mathAbove: Double?           // bottom edge of the line before the group
        var current: ReflowLine?         // line being processed (the one after the group when it closes)
        var prose: ReflowLine?           // last prose line
        var prev: ReflowLine?            // last line (of any kind)

        func closePara() {
            guard !para.isEmpty else { return }
            let s = joinLines(para)
            if !s.isEmpty { out.append(.paragraph(s)) }
            para = []
        }
        func closeMath() {
            guard !math.isEmpty else { return }
            let top = math.map(\.y).min() ?? 0
            let bottom = math.map { $0.y + $0.height }.max() ?? 0
            // Tall signs (integrals, bars, fractions) stick out of the line box: a margin of 0.6 lines,
            // but without spilling into the text line above or below.
            var lo = top - 0.6 * h, hi = bottom + 0.6 * h
            if let a = mathAbove { hi = min(hi, max(a, bottom)) }
            if let c = current { lo = max(lo, min(c.y + c.height, top)) }
            out.append(.crop(x: columnMinX, y: lo, width: w, height: hi - lo))
            math = []
        }
        /// Vertical gap between the previous line and this one (negative if they overlap)
        func gap(before line: ReflowLine) -> Double? {
            guard let p = prev else { return nil }
            return p.y - (line.y + line.height)
        }

        // Fragments attached to an equation (exponents, indices, pieces of a formula on their own "line") become
        // part of it. Fragment = at most one alphabetic word and under 60 % of the width.
        var isMath = content.map { isDisplayMath($0, columnMinX: columnMinX, columnMaxX: columnMaxX) }
        func fragment(_ l: ReflowLine) -> Bool {
            l.width < 0.6 * w && l.text.split(whereSeparator: { $0.isWhitespace }).filter(isAlphabeticWord).count <= 1
        }
        func near(_ a: ReflowLine, _ b: ReflowLine) -> Bool {       // a encima de b, casi sin hueco
            a.y - (b.y + b.height) < 1.5 * h
        }
        var changed = true
        while changed {
            changed = false
            for i in content.indices where !isMath[i] && fragment(content[i]) {
                let up = i > 0 && isMath[i - 1] && near(content[i - 1], content[i])
                let down = i + 1 < content.count && isMath[i + 1] && near(content[i], content[i + 1])
                if up || down { isMath[i] = true; changed = true }
            }
        }

        for (i, line) in content.enumerated() {
            current = line
            // 1. Hueco grande: posible figura entre dos bloques de texto
            if let g = gap(before: line), g > 3 * h {
                closePara()
                closeMath()
                out.append(.crop(x: columnMinX, y: line.y + line.height, width: w, height: g))
            }

            if isMath[i] {
                // 2. Standalone equation: added to the equation group
                closePara()
                if math.isEmpty { mathAbove = prev?.y }
                math.append(line)
            } else if isHeading(line, bodyHeight: h) {
                // 3. Encabezado
                closePara()
                closeMath()
                out.append(.heading(cleanSoftHyphens(line.text.trimmingCharacters(in: .whitespacesAndNewlines))))
                prose = nil
            } else {
                // 4. Prose: new paragraph if there is a big gap or an indent relative to the previous prose line
                closeMath()
                let g = gap(before: line) ?? 0
                let indented = prose.map { line.x - $0.x > 0.8 * h } ?? false
                if !para.isEmpty, g > 0.7 * h || indented {
                    closePara()
                }
                para.append(line.text.trimmingCharacters(in: .whitespacesAndNewlines))
                prose = line
            }
            prev = line
        }

        // 5. At the end, close whatever is still open
        current = nil
        closeMath()
        closePara()
        return out
    }

    /// Alphabetic word: at least 3 letters, not counting the punctuation `.,;:()`.
    private static func isAlphabeticWord(_ token: Substring) -> Bool {
        let stripped = token.filter { !".,;:()".contains($0) }
        return stripped.count >= 3 && stripped.allSatisfy { $0.isLetter }
    }
}
