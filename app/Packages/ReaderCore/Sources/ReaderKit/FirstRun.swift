import Foundation

/// "First time only" gate: `consume()` returns true exactly once and remembers it.
public struct FirstRunGate {
    private let defaults: UserDefaults
    private let key: String
    public init(key: String = "tutorialShown", defaults: UserDefaults = .standard) { self.key = key; self.defaults = defaults }

    public var hasShown: Bool { defaults.bool(forKey: key) }

    /// true the first time; false afterwards (also after relaunching the app).
    @discardableResult
    public func consume() -> Bool {
        guard !defaults.bool(forKey: key) else { return false }
        defaults.set(true, forKey: key)
        return true
    }
}
