import Testing
import ReaderKit

struct PaneLayoutTests {
    @Test func startsWithOneActivePane() {
        let l = PaneLayout()
        #expect(l.count == 1 && l.active == 0 && !l.isSplit)
    }

    @Test func splitMakesNewPaneActiveAndOnlyOnce() {
        var l = PaneLayout()
        let first = l.split()
        #expect(first)
        #expect(l.count == 2 && l.active == 1 && l.isSplit)
        let second = l.split()
        #expect(!second)
        #expect(l.count == 2 && l.active == 1)
    }

    @Test func closeLeavesPaneZeroActive() {
        var l = PaneLayout()
        let single = l.close(0)                    // un solo panel: no se cierra
        #expect(!single)
        l.split()
        let hi = l.close(2), lo = l.close(-1)      // índice inválido
        #expect(!hi && !lo && l.count == 2)
        let ok = l.close(0)
        #expect(ok)
        #expect(l.count == 1 && l.active == 0 && !l.isSplit)
        l.split(); l.activate(0)
        let ok2 = l.close(1)
        #expect(ok2)
        #expect(l.count == 1 && l.active == 0)
    }

    @Test func activateValidatesIndexAndChange() {
        var l = PaneLayout()
        let same = l.activate(0), missing = l.activate(1)   // ya activo / no existe
        #expect(!same && !missing)
        l.split()
        let moved = l.activate(0)
        #expect(moved && l.active == 0)
        let again = l.activate(0), over = l.activate(2), neg = l.activate(-1)
        #expect(!again && !over && !neg)
        #expect(l.active == 0)
    }

    @Test func focusNextToggles() {
        var l = PaneLayout()
        let alone = l.focusNext()
        #expect(alone == 0 && l.active == 0)       // con un panel no cambia
        l.split()
        let a = l.focusNext(), b = l.focusNext()
        #expect(a == 0 && b == 1 && l.active == 1)
    }

    @Test func canSplitAgainAfterClosing() {
        var l = PaneLayout()
        l.split(); l.close(1)
        let again = l.split()
        #expect(again)
        var expected = PaneLayout(); expected.split()
        #expect(l == expected)
    }
}
