import Foundation

/// Hooks used by App Intents / Shortcuts (public API only).
extension TunerEngine {
    /// Switches to preset mode with the given tuning (factory or custom). Returns false if unknown.
    @discardableResult
    public func applyTuning(id: String) -> Bool {
        guard let t = tunings.first(where: { $0.id == id }) else { return false }
        mode = .preset
        if instrument != t.instrument { instrument = t.instrument }
        tuningID = t.id
        return true
    }

    /// Switches to chromatic mode.
    public func applyChromaticMode() { mode = .chromatic }
}
