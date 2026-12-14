import Foundation

/// Circular navigation over N search results.
public struct SearchCursor: Equatable {
    public private(set) var count: Int
    public private(set) var index: Int?

    public init(count: Int) {
        self.count = count
        self.index = count > 0 ? 0 : nil
    }

    /// Starts at a given result (clamped to the valid range).
    public init(count: Int, startingAt index: Int) {
        self.count = count
        self.index = count > 0 ? min(max(index, 0), count - 1) : nil
    }

    /// First result on page `page` or later (wrapping to the start): to open the search
    /// near where you're reading instead of always jumping to the start of the document.
    public static func firstIndex(onOrAfterPage page: Int, resultPages: [Int]) -> Int? {
        guard !resultPages.isEmpty else { return nil }
        return resultPages.firstIndex { $0 >= page } ?? 0
    }

    public mutating func next() -> Int? {
        guard count > 0 else { return nil }
        index = ((index ?? -1) + 1) % count
        return index
    }

    public mutating func previous() -> Int? {
        guard count > 0 else { return nil }
        index = ((index ?? 0) - 1 + count) % count
        return index
    }
}

/// Search status text ("3 of 27", "Searching…", "No matches").
public enum SearchStatus {
    public static func text(query: String, searching: Bool, index: Int?, count: Int, bundle: Bundle? = nil) -> String {
        guard !query.isEmpty else { return "" }
        if searching { return count == 0 ? L("search.searching", bundle: bundle) : L("search.searchingCount", count, bundle: bundle) }
        guard count > 0 else { return L("search.none", bundle: bundle) }
        return L("search.position", (index ?? 0) + 1, count, bundle: bundle)
    }
}
