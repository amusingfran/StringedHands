import Foundation

/// Puerta de "solo la primera vez": `consume()` devuelve true una única vez y lo recuerda.
public struct FirstRunGate {
    private let defaults: UserDefaults
    private let key: String
    public init(key: String = "tutorialShown", defaults: UserDefaults = .standard) { self.key = key; self.defaults = defaults }

    public var hasShown: Bool { defaults.bool(forKey: key) }

    /// true la primera vez; false en adelante (también tras reiniciar la app).
    @discardableResult
    public func consume() -> Bool {
        guard !defaults.bool(forKey: key) else { return false }
        defaults.set(true, forKey: key)
        return true
    }
}
