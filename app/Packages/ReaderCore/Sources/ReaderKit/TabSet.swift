import Foundation

/// Lado de la vista dividida.
public enum TabSide: Int, Sendable {
    case left = 0, right = 1
    public var other: TabSide { self == .left ? .right : .left }
}

/// Tabs of a window and which are shown. Pure logic (no UI): tabs have a stable identifier,
/// `order` is the bar order and `shown` is what the panes show (1 or 2, left to right).
/// Splitting closes nothing: the side that is removed becomes just another tab.
public struct TabSet: Equatable, Sendable {
    public private(set) var order: [Int] = []
    public private(set) var shown: [Int] = []
    /// Pane with focus (index in `shown`).
    public private(set) var active = 0
    /// Pinned tab (the library): always first, never closes or moves, and doesn't count for ⌘1…⌘9.
    public private(set) var pinned: Int?
    private var nextID = 1

    public init() {}

    public var isSplit: Bool { shown.count == 2 }
    public var isEmpty: Bool { order.isEmpty }
    public var count: Int { order.count }
    public var activeTab: Int? { shown.indices.contains(active) ? shown[active] : nil }
    public func slot(of id: Int) -> Int? { shown.firstIndex(of: id) }
    public func contains(_ id: Int) -> Bool { order.contains(id) }

    /// Creates the pinned tab at the start of the bar (only one). If there were none, it is shown.
    @discardableResult
    public mutating func addPinned() -> Int {
        if let p = pinned { return p }
        let id = nextID; nextID += 1
        order.insert(id, at: 0); pinned = id
        if shown.isEmpty { shown = [id]; active = 0 }
        return id
    }
    /// Document tabs (all but the pinned one), in bar order.
    public var documents: [Int] { order.filter { $0 != pinned } }

    /// Creates a tab right after `after` (by default, the active one) without showing it. If there were none, it is shown.
    @discardableResult
    public mutating func add(after: Int? = nil) -> Int {
        let id = nextID; nextID += 1
        if let anchor = after ?? activeTab, let i = order.firstIndex(of: anchor) { order.insert(id, at: i + 1) } else { order.append(id) }
        if shown.isEmpty { shown = [id]; active = 0 }
        return id
    }

    /// New tab shown in the active pane (the one shown there stays as a background tab).
    @discardableResult
    public mutating func open() -> Int {
        let id = add()
        show(id)
        return id
    }

    /// Selects a tab: if it's already shown, its pane gets focus; otherwise it takes the active pane.
    public mutating func show(_ id: Int) {
        guard order.contains(id) else { return }
        if id == pinned || shown.isEmpty {
            shown = [id]; active = 0
        } else if let s = shown.firstIndex(of: id) {
            active = s
        } else {
            shown[active] = id
        }
    }

    /// Would dropping this tab on that side change anything? (to decide whether to draw the indicator)
    public func canDrop(_ id: Int, on side: TabSide) -> Bool {
        guard id != pinned, order.contains(id), let cur = shown.first, cur != pinned else { return false }
        return isSplit ? shown[side.rawValue] != id : cur != id
    }

    /// Dragging a tab to a side: it shows there and the other side shows what was shown before.
    /// With two panes, if it was already shown on the other side they swap; otherwise it replaces the one on that side (which stays open).
    @discardableResult
    public mutating func drop(_ id: Int, on side: TabSide) -> Bool {
        guard canDrop(id, on: side) else { return false }
        let s = side.rawValue
        if isSplit {
            if shown[1 - s] == id { shown.swapAt(0, 1) } else { shown[s] = id }
        } else {
            shown = side == .left ? [id, shown[0]] : [shown[0], id]
        }
        active = s
        return true
    }

    /// Closes a tab. With the split open, the other side remains alone; with a single pane the neighbour is shown.
    public mutating func close(_ id: Int) {
        guard id != pinned, let i = order.firstIndex(of: id) else { return }
        order.remove(at: i)
        guard let s = shown.firstIndex(of: id) else {
            if let cur = activeTab { active = shown.firstIndex(of: cur) ?? 0 }
            return
        }
        if isSplit { shown = [shown[1 - s]] }
        else { shown = order.isEmpty ? [] : [order[min(i, order.count - 1)]] }
        active = 0
    }

    /// Closes all but one, which is then shown alone.
    public mutating func closeOthers(keeping id: Int) {
        guard order.contains(id) else { return }
        order = (pinned.map { [$0] } ?? []) + (id == pinned ? [] : [id]); shown = [id]; active = 0
    }

    /// Closes pane `slot`: its tab stays in the bar and the other pane remains alone. false if there is no split.
    @discardableResult
    public mutating func closeSide(_ slot: Int) -> Bool {
        guard isSplit, (0..<2).contains(slot) else { return false }
        shown = [shown[1 - slot]]; active = 0
        return true
    }

    /// Removes the split, keeping the active pane.
    @discardableResult
    public mutating func unsplit() -> Bool { closeSide(1 - active) }

    /// Gives focus to a pane. false if it doesn't exist or already had it.
    @discardableResult
    public mutating func activateSlot(_ slot: Int) -> Bool {
        guard shown.indices.contains(slot), slot != active else { return false }
        active = slot; return true
    }

    /// Toggles focus between panes; with only one it does nothing.
    public mutating func focusNextSlot() { if isSplit { active = 1 - active } }

    /// Next (+1) or previous (−1) tab from the active one, wrapping around.
    public mutating func select(offset: Int) {
        guard let cur = activeTab, let i = order.firstIndex(of: cur), order.count > 1 else { return }
        show(order[((i + offset) % order.count + order.count) % order.count])
    }

    /// ⌘1…⌘9: document number `n` (1 = first, not counting the pinned tab); ⌘9 goes to the last, as in browsers. false if it doesn't exist.
    @discardableResult
    public mutating func select(number n: Int) -> Bool {
        let docs = documents
        guard n >= 1, !docs.isEmpty else { return false }
        if n == 9 { show(docs[docs.count - 1]); return true }
        guard n <= docs.count else { return false }
        show(docs[n - 1]); return true
    }

    /// Reorders the bar: the tab moves to slot `index` (counted before removing it from its place).
    public mutating func move(_ id: Int, toIndex index: Int) {
        guard id != pinned, let from = order.firstIndex(of: id) else { return }
        order.remove(at: from)
        let to = max(pinned == nil ? 0 : 1, min(order.count, index > from ? index - 1 : index))
        order.insert(id, at: to)
    }
}

/// Bounded stack of closed documents (⇧⌘T reopens them from newest to oldest). Pure logic: stores paths.
public struct ClosedTabStack: Equatable, Sendable {
    public private(set) var paths: [String] = []
    public let limit: Int
    public init(limit: Int = 12) { self.limit = max(1, limit) }
    public var isEmpty: Bool { paths.isEmpty }

    /// Records a closed document; if it was already in the stack it moves to the top (no duplicates).
    public mutating func push(_ path: String) {
        paths.removeAll { $0 == path }
        paths.append(path)
        if paths.count > limit { paths.removeFirst(paths.count - limit) }
    }
    /// The most recently closed one that satisfies `isValid` (e.g. the file still exists); invalid ones are dropped.
    public mutating func pop(where isValid: (String) -> Bool = { _ in true }) -> String? {
        while let p = paths.popLast() { if isValid(p) { return p } }
        return nil
    }
}
