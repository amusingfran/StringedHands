import Foundation

/// Pane layout of a window: one or two, with one active. Pure logic (no UI).
public struct PaneLayout: Equatable {
    public private(set) var count: Int = 1
    public private(set) var active: Int = 0

    public init() {}

    public var isSplit: Bool { count == 2 }

    /// 1 -> 2. The new pane (index 1) becomes active. false if there are already two.
    @discardableResult
    public mutating func split() -> Bool {
        guard count == 1 else { return false }
        count = 2; active = 1
        return true
    }

    /// Closes pane `index`. The remaining one becomes 0 and active. false with a single pane or an invalid index.
    @discardableResult
    public mutating func close(_ index: Int) -> Bool {
        guard count == 2, (0..<count).contains(index) else { return false }
        count = 1; active = 0
        return true
    }

    /// Activates a pane. false if the index doesn't exist or was already active.
    @discardableResult
    public mutating func activate(_ index: Int) -> Bool {
        guard (0..<count).contains(index), index != active else { return false }
        active = index
        return true
    }

    /// Toggles between panes and returns the active one; with one pane returns 0.
    public mutating func focusNext() -> Int {
        if count > 1 { active = (active + 1) % count }
        return active
    }
}
