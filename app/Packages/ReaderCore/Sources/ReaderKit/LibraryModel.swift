import Foundation
import CoreGraphics

// Pure logic of the library page: continue reading, list diffs, grid measurements,
// deterministic colour of typographic covers, note count and cached reading progress.

extension LibraryQuery {
    /// The `limit` started-and-unfinished books opened most recently (independent of search and filter).
    public static func continueReading(_ items: [LibraryItem], limit: Int = 5) -> [LibraryItem] {
        Array(items.filter { $0.isInProgress && $0.lastOpened != nil }
            .sorted { ($0.lastOpened ?? .distantPast) > ($1.lastOpened ?? .distantPast) }
            .prefix(limit))
    }
}

/// Changes between two lists of items identified by path, in the sense of `performBatchUpdates`:
/// `deletes` and the source of `moves` are old indices; `inserts` and the destination of `moves`, new indices.
/// `changed` (new indices) are items still present with different content: reconfigured without recreating their cell.
public struct LibraryDiff: Equatable, Sendable {
    public var deletes: [Int] = [], inserts: [Int] = [], changed: [Int] = []
    public var moves: [(from: Int, to: Int)] = []
    public static func == (a: LibraryDiff, b: LibraryDiff) -> Bool {
        a.deletes == b.deletes && a.inserts == b.inserts && a.changed == b.changed
            && a.moves.map { [$0.from, $0.to] } == b.moves.map { [$0.from, $0.to] }
    }
    public var isEmpty: Bool { deletes.isEmpty && inserts.isEmpty && moves.isEmpty && changed.isEmpty }
    /// How many cells are created, deleted or moved.
    public var structuralCount: Int { deletes.count + inserts.count + moves.count }

    public static func compute(old: [LibraryItem], new: [LibraryItem]) -> LibraryDiff {
        var oldIndex: [String: Int] = [:]
        for (i, it) in old.enumerated() { oldIndex[it.path] = i }
        var d = LibraryDiff()
        var newPaths = Set<String>()
        var common: [(new: Int, old: Int)] = []
        for (j, it) in new.enumerated() {
            newPaths.insert(it.path)
            if let i = oldIndex[it.path] {
                common.append((j, i))
                if old[i] != it { d.changed.append(j) }
            } else { d.inserts.append(j) }
        }
        for (i, it) in old.enumerated() where !newPaths.contains(it.path) { d.deletes.append(i) }
        // Those forming the longest increasing subsequence (by old index) keep their relative order: they don't move.
        let stay = longestIncreasing(common.map(\.old))
        for (k, c) in common.enumerated() where !stay.contains(k) { d.moves.append((from: c.old, to: c.new)) }
        return d
    }

    /// Positions (in `seq`) of a strictly increasing subsequence of maximum length.
    static func longestIncreasing(_ seq: [Int]) -> Set<Int> {
        var tails: [Int] = [], prev = [Int](repeating: -1, count: seq.count)
        for (i, v) in seq.enumerated() {
            var lo = 0, hi = tails.count
            while lo < hi { let m = (lo + hi) / 2; if seq[tails[m]] < v { lo = m + 1 } else { hi = m } }
            if lo > 0 { prev[i] = tails[lo - 1] }
            if lo == tails.count { tails.append(i) } else { tails[lo] = i }
        }
        var out = Set<Int>(); var k = tails.last ?? -1
        while k >= 0 { out.insert(k); k = prev[k] }
        return out
    }

    /// Applies the diff to a list of paths as a collection view does (to check it is consistent).
    public func apply(to old: [String], newCount: Int, newPaths: [String]) -> [String?] {
        var out = [String?](repeating: nil, count: newCount)
        for i in inserts { out[i] = newPaths[i] }
        let gone = Set(deletes).union(moves.map(\.from))
        for m in moves { out[m.to] = old[m.from] }
        var rest = old.indices.filter { !gone.contains($0) }.map { old[$0] }.makeIterator()
        for j in out.indices where out[j] == nil { out[j] = rest.next() }
        return out
    }
}

/// Grid measurements: 2:3 covers at least 120 pt wide, columns that fill the available width.
public enum LibraryGridMetrics {
    public static let minCover: CGFloat = 120, spacing: CGFloat = 28, aspect: CGFloat = 1.5
    public static func columns(width: CGFloat) -> Int { max(1, Int(((width + spacing) / (minCover + spacing)).rounded(.down))) }
    /// Cover (and cell) width for that usable width.
    public static func coverWidth(width: CGFloat) -> CGFloat {
        let n = CGFloat(columns(width: width))
        return max(minCover, ((width - (n - 1) * spacing) / n).rounded(.down))
    }
    public static func coverHeight(width: CGFloat) -> CGFloat { (coverWidth(width: width) * aspect).rounded() }
    /// Pixels to decode: rounded up to multiples of 64 so resizing the window doesn't create
    /// a cache entry per width.
    public static func pixelBucket(_ px: Int) -> Int { max(64, (px + 63) / 64 * 64) }
    public static func rows(count: Int, columns: Int) -> Int { columns > 0 ? (count + columns - 1) / columns : 0 }

    /// Lays out the filters in order and starts another row when the next one doesn't fit.
    public static func filterFrames(widths: [CGFloat], width: CGFloat, height: CGFloat, gap: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0
        return widths.map { preferredWidth in
            let itemWidth = min(preferredWidth, width)
            if x > 0, x + itemWidth > width {
                x = 0
                y += height + gap
            }
            let frame = CGRect(x: x, y: y, width: itemWidth, height: height)
            x = frame.maxX + gap
            return frame
        }
    }
}

/// Typographic cover: the hue depends only on the title (64-bit FNV-1a over the folded title), stable across runs.
public enum CoverPlaceholder {
    private static func hash(_ title: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in LibraryText.fold(title.trimmingCharacters(in: .whitespacesAndNewlines)).utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }
    public static func hue(for title: String) -> Double { Double(hash(title) % 360) / 360 }
    /// Position in a palette of `count` colours (the same for the same title).
    public static func index(for title: String, count: Int) -> Int { count > 0 ? Int((hash(title) >> 8) % UInt64(count)) : 0 }
}

/// Notes + pins + annotations of a document, read from their JSON (only when loading the library; the result goes in the cache).
public enum NotesCounter {
    static var defaultRoot: URL { NotesFile.appSupport("") }
    private static func files(_ id: String, _ root: URL) -> [URL] {
        ["annotations", "pins", "notes"].map { root.appendingPathComponent($0).appendingPathComponent("\(id).json") }
    }
    /// Cheap stamp (size and date of the three JSON files): if it doesn't change, the saved count still holds.
    public static func stamp(documentID: String, root: URL? = nil) -> Double {
        var s = 0.0
        for u in files(documentID, root ?? defaultRoot) {
            guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
            s += (v.contentModificationDate?.timeIntervalSince1970 ?? 0) + Double(v.fileSize ?? 0)
        }
        return s
    }
    public static func count(documentID: String, root: URL? = nil) -> Int {
        let f = files(documentID, root ?? defaultRoot)
        func json(_ u: URL) -> Any? { (try? Data(contentsOf: u)).flatMap { try? JSONSerialization.jsonObject(with: $0) } }
        var n = 0
        if let a = json(f[0]) as? [Any] { n += a.count }
        if let p = (json(f[1]) as? [String: Any])?["pins"] as? [Any] { n += p.count }
        if let s = (json(f[2]) as? [String: Any])?["summary"] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { n += 1 }
        return n
    }
}

/// Saved session of each document, read once while the file doesn't change (the library reads it on load,
/// not on every refresh). `clear()` when releasing the library.
public enum SessionProgressCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var memo: [String: (stamp: Double, state: SessionState?)] = [:]
    public static func lookup(documentID: String, directory: URL = SessionStore.defaultDirectory) -> SessionState? {
        let url = directory.appendingPathComponent("\(documentID).json")
        guard let v = try? url.resourceValues(forKeys: [.contentModificationDateKey]) else { return nil }
        let stamp = v.contentModificationDate?.timeIntervalSince1970 ?? 0
        lock.lock()
        if let m = memo[directory.path + documentID], m.stamp == stamp { lock.unlock(); return m.state }
        lock.unlock()
        let st = SessionStore(directory: directory, documentID: documentID).load()
        lock.lock(); memo[directory.path + documentID] = (stamp, st); lock.unlock()
        return st
    }
    public static func clear() { lock.lock(); memo = [:]; lock.unlock() }
}
