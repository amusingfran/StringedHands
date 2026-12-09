import Testing
import AppKit
import ReaderPDF

@Suite(.serialized) @MainActor struct ShortcutTests {
    func key(_ chars: String, _ mods: NSEvent.ModifierFlags, window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: window.windowNumber,
                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 0)!
    }

    @Test func commandShortcutsFireTheirActionAndNothingElse() {
        let w = ReaderWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        var fired: [String] = []
        w.commandShortcuts = ["l": { fired.append("l") }, "[": { fired.append("[") }, "]": { fired.append("]") }]
        #expect(w.performKeyEquivalent(with: key("l", .command, window: w)))
        #expect(w.performKeyEquivalent(with: key("[", .command, window: w)))
        #expect(w.performKeyEquivalent(with: key("]", .command, window: w)))
        #expect(fired == ["l", "[", "]"])
        // Con otros modificadores o sin ⌘ no actúa: no roba ⇧⌘L ni la letra "l" suelta.
        #expect(!w.performKeyEquivalent(with: key("l", [.command, .shift], window: w)))
        #expect(!w.performKeyEquivalent(with: key("l", [], window: w)))
        #expect(!w.performKeyEquivalent(with: key("x", .command, window: w)))
        #expect(fired.count == 3)
    }
}
