import Foundation

public enum RefKind: String, Codable, Sendable { case equation, figure, section, chapter, citation }

public struct Reference: Equatable, Sendable {
    public let kind: RefKind
    public let number: String
    public let range: NSRange
    public init(kind: RefKind, number: String, range: NSRange) { self.kind = kind; self.number = number; self.range = range }
    public var key: String { "\(kind.rawValue):\(number)" }
}

/// Detects cross-references ("Ec. (3.14)", "(3.14)", "Fig. 2", "Sección 2.1", "Cap. 5") in Spanish and English.
public enum RefParser {
    private static let num = #"\d{1,3}(?:[.\-]\d{1,3})*"#
    private static let patterns: [(RefKind, NSRegularExpression)] = {
        let defs: [(RefKind, String)] = [
            (.equation, #"(?:\bEcs?\.?|\bEcuaci(?:ó|o)n(?:es)?|\bEqs?\.?|\bEquations?)\s*\(?\s*(\#(num))[a-z]?\s*\)?"#),
            (.figure,   #"\b(?:Figs?\.?|Figuras?|Figures?)\s*(\#(num))"#),
            (.chapter,  #"\b(?:Cap(?:í|i)tulo|Cap\.?|Chapter|Ch\.)\s*(\d{1,3})\b"#),
            (.section,  #"(?:\bSecci(?:ó|o)n|\bSec\.?|\bSection|§)\s*(\d{1,3}(?:\.\d{1,3})*)"#),
            (.equation, #"\((\#(num))[a-z]?\)"#),
        ]
        return defs.map { ($0.0, try! NSRegularExpression(pattern: $0.1, options: [.caseInsensitive])) }
    }()

    public static func find(in text: String) -> [Reference] {
        let ns = text as NSString
        var out: [Reference] = []
        for (kind, re) in patterns {
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound else { continue }
                if out.contains(where: { NSIntersectionRange($0.range, m.range).length > 0 }) { continue }
                // "(638)", "(0)": a lone integer of 3+ digits, or zero, is not a label (pages, years, indices).
                if kind == .equation, m.range.length == ns.substring(with: m.range(at: 1)).count + 2 {
                    let t = ns.substring(with: m.range(at: 1))
                    if let v = Int(t), v == 0 || v > 99 { continue }
                }
                out.append(Reference(kind: kind, number: ns.substring(with: m.range(at: 1)), range: m.range))
            }
        }
        for c in CitationParser.find(in: text) where !out.contains(where: { NSIntersectionRange($0.range, c.range).length > 0 }) { out.append(c) }
        return out.sorted { $0.range.location < $1.range.location }
    }

    public static func reference(at index: Int, in refs: [Reference]) -> Reference? {
        refs.first { NSLocationInRange(index, $0.range) }
    }

    private static let proseBefore = try! NSRegularExpression(
        pattern: #"(?:\b(?:Eqs?|Ecs?|Equations?|Ecuaci(?:ó|o)n(?:es)?|by|in|of|and|to|from|see|with|via|using|y|en|de|por|con|ver)\.?|[A-Za-zÀ-ÿ]{3,}[.,;:]?)\s*$"#,
        options: [.caseInsensitive])

    /// Does the text before a label end in prose (a word or "Eq.")? Then it is a citation, not a label.
    public static func looksLikeProse(_ before: String) -> Bool {
        proseBefore.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) != nil
    }
}

/// Bibliographic citations: numeric "[12]", "[3, 7]", "[3–5]" and author–year "(Smith 2019)", "Smith et al. (2019)".
/// One Reference per item, with its own range; `number` is the key: "12" or "Smith|2019a".
public enum CitationParser {
    private static let name = #"[A-ZÀ-ÝĀ-ž][\p{L}'’\-]+"#
    private static let year = #"(?:1[5-9]|20)\d{2}"#
    private static let numeric = try! NSRegularExpression(pattern: #"\[\s*(\d{1,3}(?:\s*[,;–—\-]\s*\d{1,3})*)\s*\]"#)
    private static let digits = try! NSRegularExpression(pattern: #"\d{1,3}"#)
    private static let paren = try! NSRegularExpression(pattern: #"\(([^()\n]{4,240})\)"#)
    private static let item = try! NSRegularExpression(pattern:
        #"(?:(?:see|cf\.|e\.g\.,?|i\.e\.,?|ver|v[ée]ase)\s+)?(\#(name))(?:\s+et\s+al\.?|(?:,|\s)\s*(?:and|&|y|e)\s+\#(name)|,\s*\#(name)\s*(?:,|\s)\s*(?:and|&|y)\s+\#(name))?,?\s+(\#(year))([a-z])?(?![\d\p{L}])"#)
    private static let narrative = try! NSRegularExpression(pattern:
        #"(\#(name))(?:\s+et\s+al\.?|\s+(?:and|&|y|e)\s+\#(name))?\s+\((\#(year))([a-z])?(?:[,;][^()\n]{0,40})?\)"#)
    private static let stop: Set<String> = ["Fig", "Figure", "Figura", "Eq", "Ec", "Table", "Tabla", "Section", "Sección", "Chapter", "Capítulo", "In", "En", "Year", "Año", "Since", "Desde", "Before", "After", "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December", "Enero", "Febrero", "Marzo", "Abril", "Mayo", "Junio", "Julio", "Agosto", "Septiembre", "Octubre", "Noviembre", "Diciembre"]

    public static func find(in text: String) -> [Reference] {
        let ns = text as NSString, all = NSRange(location: 0, length: ns.length)
        var out: [Reference] = []
        // Numeric.
        for m in numeric.matches(in: text, range: all) {
            // Not a citation if it follows a function/index symbol ("f[2]", "a[0,1]", "x)[1]") or opens a line (a bibliography entry).
            if m.range.location > 0 {
                let c = ns.character(at: m.range.location - 1)
                if let u = Unicode.Scalar(c) {
                    if CharacterSet.decimalDigits.contains(u) || u.value == 41 || u.value == 93 { continue }
                    if CharacterSet.letters.contains(u) {
                        var i = m.range.location - 1
                        while i >= 0, let v = Unicode.Scalar(ns.character(at: i)), CharacterSet.letters.contains(v) { i -= 1 }
                        if m.range.location - 1 - i <= 2 { continue }
                    }
                    if u.value == 10 || u.value == 13 { continue }
                }
            } else { continue }
            let inner = m.range(at: 1)
            let items = digits.matches(in: text, range: inner).map { ($0.range, ns.substring(with: $0.range)) }
            if items.contains(where: { Int($0.1) == 0 }) { continue }            // «[0,1]»: intervalo, no cita
            for (r, n) in items { out.append(Reference(kind: .citation, number: String(Int(n)!), range: r)) }
        }
        // Author–year in parentheses (several separated by ";").
        for m in paren.matches(in: text, range: all) {
            let inner = m.range(at: 1)
            var start = inner.location
            let end = NSMaxRange(inner)
            while start < end {
                let semi = ns.range(of: ";", range: NSRange(location: start, length: end - start))
                let stop = semi.location == NSNotFound ? end : semi.location
                let seg = NSRange(location: start, length: stop - start)
                if let im = item.firstMatch(in: text, options: [.anchored], range: NSRange(location: skipSpaces(ns, seg), length: stop - skipSpaces(ns, seg))),
                   let ref = reference(ns, im, nameAt: 1, yearAt: im.numberOfRanges - 2, suffixAt: im.numberOfRanges - 1, full: false) { out.append(ref) }
                start = stop + 1
            }
        }
        // Narrativas: «Smith (2019)», «Smith et al. (2019)».
        for m in narrative.matches(in: text, range: all) {
            if let ref = reference(ns, m, nameAt: 1, yearAt: m.numberOfRanges - 2, suffixAt: m.numberOfRanges - 1, full: true) { out.append(ref) }
        }
        return out
    }

    private static func skipSpaces(_ ns: NSString, _ r: NSRange) -> Int {
        var i = r.location
        while i < NSMaxRange(r), ns.character(at: i) == 32 { i += 1 }
        return i
    }

    private static func reference(_ ns: NSString, _ m: NSTextCheckingResult, nameAt: Int, yearAt: Int, suffixAt: Int, full: Bool) -> Reference? {
        var n = ns.substring(with: m.range(at: nameAt))
        for suf in ["’s", "'s", "’", "'"] where n.hasSuffix(suf) && n.count > suf.count + 1 { n.removeLast(suf.count); break }   // posesivo: «Piaget’s (1970)»
        guard !stop.contains(n), m.range(at: yearAt).location != NSNotFound else { return nil }
        let y = ns.substring(with: m.range(at: yearAt))
        let s = m.range(at: suffixAt).location == NSNotFound ? "" : ns.substring(with: m.range(at: suffixAt))
        return Reference(kind: .citation, number: "\(n)|\(y)\(s)", range: full ? m.range : NSRange(location: m.range.location, length: m.range.length))
    }

    /// Author–year key "Smith|2019a" -> (surname, year, suffix); nil if the key is numeric.
    public static func parseKey(_ key: String) -> (surname: String, year: String, suffix: String)? {
        let p = key.split(separator: "|", omittingEmptySubsequences: false)
        guard p.count == 2, p[1].count >= 4 else { return nil }
        return (String(p[0]), String(p[1].prefix(4)), String(p[1].dropFirst(4)))
    }

    /// Does the line open a numeric bibliography entry ("[12] …", "12. …"; not "12 …") with that number?
    public static func startsNumericEntry(_ line: String, number: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        let rest: Substring
        if t.hasPrefix("[\(number)]") { rest = t.dropFirst(number.count + 2) }
        else if t.hasPrefix("\(number).") { rest = t.dropFirst(number.count + 1); guard rest.isEmpty || rest.first == " " || rest.first == "\u{A0}" else { return false } }
        else { return false }
        // "[21] for the details" is prose citing at line start, not an entry: the text continues in lowercase.
        guard let c = rest.drop(while: { $0 == " " || $0 == "\u{A0}" }).first else { return false }
        return (c.isLetter && !c.isLowercase) || c.isNumber || "“\"‘'(".contains(c)
    }
    /// Does the line open any numeric entry ("[7] …" or "7. …")? Used to cut the region.
    public static func startsAnyNumericEntry(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.range(of: #"^(?:\[\d{1,3}\]|\d{1,3}\.(?=\s|$))"#, options: .regularExpression) != nil
    }
    /// Does the text contain the year (with the letter if asked)? "2019" doesn't match "20195", nor "2019a" when "2019b" was asked.
    public static func containsYear(_ text: String, year: String, suffix: String) -> Bool {
        let pat = suffix.isEmpty ? "(?<!\\d)\(year)(?![\\d])" : "(?<!\\d)\(year)\(suffix)(?![\\p{L}\\d])"
        return text.range(of: pat, options: .regularExpression) != nil
    }
}
