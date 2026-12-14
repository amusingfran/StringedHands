import Foundation
import CoreGraphics

// Optional on-demand OCR (decision D6): Foundation and CoreGraphics only. The engine (Vision) lives in ReaderPDF.

/// A recognised line. The rectangle is in unrotated, absolute PDF page space (PDFKit's), origin bottom-left.
public struct OCRLine: Codable, Equatable, Sendable {
    public var text: String
    public var x: Double, y: Double, w: Double, h: Double
    public var confidence: Float
    public init(text: String, rect: CGRect, confidence: Float) {
        self.text = text; x = rect.minX; y = rect.minY; w = rect.width; h = rect.height; self.confidence = confidence
    }
    public var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

/// Result for a page, as saved in `ocr/<documentID>/<page>.json`.
public struct OCRPage: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version: Int
    public var page: Int
    public var lines: [OCRLine]
    public init(page: Int, lines: [OCRLine], version: Int = OCRPage.currentVersion) { self.version = version; self.page = page; self.lines = lines }
}

/// A search match within a line.
public struct OCRMatch: Equatable, Sendable {
    public var lineIndex: Int
    public var rect: CGRect
}

public enum OCRText {
    /// Lowercase without diacritics (for comparison).
    public static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// Matches of `query` (ignoring case and accents) within each line. The rectangle is the part of the
    /// line proportional to the matching characters (Vision gives one box per line, not per letter). Doesn't cross line breaks.
    public static func matches(in lines: [OCRLine], query: String) -> [OCRMatch] {
        let q = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !q.isEmpty else { return [] }
        var out: [OCRMatch] = []
        for (i, line) in lines.enumerated() {
            let t = fold(line.text)
            let n = t.count
            guard n >= q.count, n > 0 else { continue }
            var from = t.startIndex
            while from < t.endIndex, let r = t.range(of: q, range: from..<t.endIndex) {
                let lo = t.distance(from: t.startIndex, to: r.lowerBound), hi = t.distance(from: t.startIndex, to: r.upperBound)
                let rect = CGRect(x: line.x + line.w * Double(lo) / Double(n), y: line.y,
                                  width: max(line.w * Double(hi - lo) / Double(n), 1), height: line.h)
                out.append(OCRMatch(lineIndex: i, rect: rect))
                from = r.upperBound
            }
        }
        return out
    }

    /// Lines in reading order: top to bottom; at equal height (same visual line), left to right.
    public static func readingOrder(_ lines: [OCRLine]) -> [OCRLine] {
        lines.sorted { a, b in
            let tol = 0.5 * min(a.h, b.h)
            if abs((a.y + a.h) - (b.y + b.h)) > tol { return a.y + a.h > b.y + b.h }
            return a.x < b.x
        }
    }

    /// Lines the rectangle touches: covers at least 30 % of their height and some of their width.
    public static func lines(intersecting rect: CGRect, in lines: [OCRLine]) -> [OCRLine] {
        let hit = lines.filter { l in
            let i = l.rect.intersection(rect)
            return !i.isNull && i.width > 1 && i.height >= 0.3 * l.h
        }
        return readingOrder(hit)
    }

    /// Text of the lines the rectangle touches, joined as one paragraph (end-of-line hyphens resolved).
    public static func text(in rect: CGRect, lines: [OCRLine]) -> String {
        ReflowBuilder.joinLines(Self.lines(intersecting: rect, in: lines).map(\.text))
    }

    /// Rectangle enclosing the lines (nil if none).
    public static func union(_ lines: [OCRLine]) -> CGRect? {
        let u = lines.map(\.rect).reduce(CGRect.null) { $0.union($1) }
        return u.isNull ? nil : u
    }

    /// Paragraphs of a recognised page: lines are sorted top to bottom, and a vertical gap larger than
    /// 0.7 times the typical line height starts a new paragraph. Stray page numbers and short headers/footers
    /// in the margins (top 7 %, bottom 5 % of `pageRect`) are dropped. Lines with confidence below `minConfidence`
    /// (equations) and their labels are grouped into page crops, not text. Single column.
    public static func blocks(lines: [OCRLine], pageRect: CGRect?, minConfidence: Float = 0.6) -> [ReflowBlock] {
        var ls = readingOrder(lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        if let pr = pageRect, pr.height > 0 {
            ls = ls.filter { l in
                let t = l.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if (1...4).contains(t.count), t.allSatisfy({ $0.isASCII && $0.isNumber }) { return false }
                let mid = l.y + l.h / 2
                let inMargin = mid > pr.maxY - 0.07 * pr.height || mid < pr.minY + 0.05 * pr.height
                return !(inMargin && t.count < 100)
            }
        }
        guard !ls.isEmpty else { return [] }
        let hs = ls.map(\.h).sorted()
        let body = hs[hs.count / 2]
        // Doubtful lines (equations, symbols): low confidence, or a "(3.2.1)" label level with one of them
        let tag = try! Regex(#"^\(\d+(?:\.\d+)*[a-z]?\)$"#)
        let low = ls.map { $0.confidence < minConfidence }
        var isLow = low
        for (i, l) in ls.enumerated() where !low[i] && l.text.trimmingCharacters(in: .whitespaces).wholeMatch(of: tag) != nil {
            let mid = l.y + l.h / 2
            if ls.indices.contains(where: { low[$0] && ls[$0].y <= mid && mid <= ls[$0].y + ls[$0].h }) { isLow[i] = true }
        }
        var out: [ReflowBlock] = []
        var para: [String] = []
        var group: [OCRLine] = []
        func close() {
            let s = ReflowBuilder.joinLines(para)
            if !s.isEmpty { out.append(.paragraph(s)) }
            para = []
        }
        func closeGroup() {
            guard let u = union(group) else { return }
            let padY = 0.4 * body
            out.append(.crop(x: u.minX - 4, y: u.minY - padY, width: u.width + 8, height: u.height + 2 * padY))
            group = []
        }
        var prevBottom: Double?
        for (i, l) in ls.enumerated() {
            if isLow[i] {
                close()
                if let g = group.map(\.y).min(), g - (l.y + l.h) > 0.8 * body { closeGroup() }
                group.append(l)
            } else {
                closeGroup()
                if let pb = prevBottom, pb - (l.y + l.h) > 0.7 * body { close() }
                para.append(l.text)
            }
            prevBottom = l.y
        }
        close(); closeGroup()
        return out
    }
}

/// Disk cache policy: total cap and which book folders to delete (least recently modified first).
public enum OCRCachePolicy {
    public struct Folder: Equatable, Sendable {
        public var name: String, bytes: Int, modified: Date
        public init(name: String, bytes: Int, modified: Date) { self.name = name; self.bytes = bytes; self.modified = modified }
    }
    public static let capBytes = 200 * 1024 * 1024
    public static let targetBytes = 150 * 1024 * 1024

    /// Folders to delete to get back under `target` if the total exceeds `cap`; `keep` (the open book) goes last.
    public static func foldersToDelete(_ folders: [Folder], cap: Int = capBytes, target: Int = targetBytes, keep: String? = nil) -> [String] {
        var total = folders.reduce(0) { $0 + $1.bytes }
        guard total > cap else { return [] }
        var out: [String] = []
        for f in folders.sorted(by: { a, b in
            if (a.name == keep) != (b.name == keep) { return b.name == keep }
            return a.modified < b.modified
        }) {
            if total <= target { break }
            out.append(f.name); total -= f.bytes
        }
        return out
    }
}

/// Small LRU (recent pages in memory).
public struct OCRMemoryLRU: Sendable {
    public let capacity: Int
    public private(set) var order: [Int] = []
    private var items: [Int: [OCRLine]] = [:]
    public init(capacity: Int = 5) { self.capacity = max(1, capacity) }
    public mutating func get(_ page: Int) -> [OCRLine]? {
        guard let v = items[page] else { return nil }
        order.removeAll { $0 == page }; order.append(page)
        return v
    }
    public mutating func put(_ page: Int, _ lines: [OCRLine]) {
        items[page] = lines
        order.removeAll { $0 == page }; order.append(page)
        while order.count > capacity { items.removeValue(forKey: order.removeFirst()) }
    }
    public mutating func removeAll() { order = []; items = [:] }
}

/// One-line message from the `readerocr` helper (stdout). `warming`/`ready`: Vision warming up at launch;
/// `start N`/`done N`/`fail N`: one request (0-based page).
public enum OCRHelperMessage: Equatable, Sendable {
    case warming, ready
    case start(Int), done(Int), fail(Int)

    public static func parse(_ line: String) -> OCRHelperMessage? {
        let f = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        switch (f.first, f.count) {
        case ("warming", 1): return .warming
        case ("ready", 1): return .ready
        case ("start", 2): return Int(f[1]).map { .start($0) }
        case ("done", 2): return Int(f[1]).map { .done($0) }
        case ("fail", 2): return Int(f[1]).map { .fail($0) }
        default: return nil
        }
    }
    public var line: String {
        switch self {
        case .warming: return "warming"
        case .ready: return "ready"
        case .start(let n): return "start \(n)"
        case .done(let n): return "done \(n)"
        case .fail(let n): return "fail \(n)"
        }
    }
}

/// What the interface shows about OCR: preparing Vision, recognising a page, or nothing.
public enum OCRPhase: Equatable, Sendable {
    case idle, warming
    case recognizing(Int)

    /// Fase tras un mensaje del ayudante.
    public func after(_ m: OCRHelperMessage) -> OCRPhase {
        switch m {
        case .warming: return .warming
        case .ready, .done, .fail: return .idle
        case .start(let n): return .recognizing(n)
        }
    }
}
