import AppKit

/// Ventana que atiende ⌘L, ⌘[ y ⌘] ella misma: con la barra de herramientas actual los atajos de menú
/// de la entrada «Ir» no llegaban a su acción (se comprobó registrando los eventos de teclado).
public final class ReaderWindow: NSWindow {
    /// Atajos ⌘ + tecla (sin Mayús, ⌥ ni ⌃) → acción.
    public var commandShortcuts: [String: () -> Void] = [:]

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if mods == .command, let c = event.charactersIgnoringModifiers, let h = commandShortcuts[c] { h(); return true }
        return super.performKeyEquivalent(with: event)
    }
}
