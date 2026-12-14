import AppKit

/// Window that handles ⌘L, ⌘[ and ⌘] itself: with the current toolbar the menu shortcuts
/// of the "Go" item didn't reach their action (confirmed by logging key events).
public final class ReaderWindow: NSWindow {
    /// ⌘ + key shortcuts (without Shift, ⌥ or ⌃) → action.
    public var commandShortcuts: [String: () -> Void] = [:]

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if mods == .command, let c = event.charactersIgnoringModifiers, let h = commandShortcuts[c] { h(); return true }
        return super.performKeyEquivalent(with: event)
    }
}
