import Foundation

/// Margin auto-crop. A handful of pages are sampled (grey thumbnail of ~200 px), the content rectangle of each is
/// found, and they are joined with robust (percentile) edges so the crop is
/// stable across pages. Even and odd pages separately: in books the margins are mirrored.
public enum AutoCrop {
    /// Joins rectangles trimming `trim` (a fraction) of extreme values on each edge, to ignore odd pages
    /// (covers, full-bleed figures) without letting them decide the crop of the whole document.
    public static func robustUnion(_ rects: [CGRect], trim: Double = 0.08) -> CGRect? {
        guard !rects.isEmpty else { return nil }
        func pick(_ v: [CGFloat], low: Bool) -> CGFloat {
            let s = v.sorted(); let k = min(Int(Double(s.count) * trim), (s.count - 1) / 2)
            return low ? s[k] : s[s.count - 1 - k]
        }
        let x0 = pick(rects.map(\.minX), low: true), x1 = pick(rects.map(\.maxX), low: false)
        let y0 = pick(rects.map(\.minY), low: true), y1 = pick(rects.map(\.maxY), low: false)
        guard x1 > x0, y1 > y0 else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    public struct Result: Equatable, Sendable {
        public var even: CGRect, odd: CGRect      // 0-based page index: even = 0, 2, 4…
        public init(even: CGRect, odd: CGRect) { self.even = even; self.odd = odd }
        public func rect(forPage i: Int) -> CGRect { i % 2 == 0 ? even : odd }
    }
}

/// Reading state of a document (position and zoom), to resume where you left off.
public struct SessionState: Codable, Equatable, Sendable {
    public var page: Int, x: Double, y: Double
    public var scale: Double?          // nil = ajustar al ancho
    public var autoCrop: Bool
    public var pageCount: Int?         // for progress in the library (optional; old JSON lacks it)
    public var lastOpened: Date?       // last time it was saved/opened (optional)
    public init(page: Int, x: Double, y: Double, scale: Double?, autoCrop: Bool, pageCount: Int? = nil, lastOpened: Date? = nil) {
        self.page = page; self.x = x; self.y = y; self.scale = scale; self.autoCrop = autoCrop
        self.pageCount = pageCount; self.lastOpened = lastOpened
    }
}

public struct SessionStore {
    private let url: URL
    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reader/session", isDirectory: true)
    }
    public init(directory: URL = SessionStore.defaultDirectory, documentID: String) {
        url = directory.appendingPathComponent("\(documentID).json")
    }
    public func load() -> SessionState? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SessionState.self, from: d)
    }
    public func save(_ s: SessionState) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) }
    }
}
