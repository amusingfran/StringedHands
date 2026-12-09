import Testing
import ReaderKit

struct TabSetTests {
    /// Tres pestañas a, b, c con c a la vista.
    func three() -> (TabSet, Int, Int, Int) {
        var t = TabSet()
        let a = t.open(), b = t.open(), c = t.open()
        return (t, a, b, c)
    }

    @Test func firstTabIsShownAndOpenReplacesActiveSlot() {
        var t = TabSet()
        #expect(t.isEmpty && t.activeTab == nil)
        let a = t.open()
        #expect(t.order == [a] && t.shown == [a] && t.activeTab == a && !t.isSplit)
        let b = t.open()
        #expect(t.order == [a, b] && t.shown == [b])
    }

    @Test func newTabGoesRightAfterTheActiveOne() {
        var (t, a, b, c) = three()
        t.show(a)
        let d = t.open()
        #expect(t.order == [a, d, b, c] && t.shown == [d])
    }

    @Test func showSelectsHiddenTabInActiveSlotAndFocusesVisibleOne() {
        var (t, a, b, c) = three()
        t.show(a)
        #expect(t.shown == [a])
        t.drop(c, on: .right)                 // a | c, activo c
        #expect(t.shown == [a, c] && t.active == 1)
        t.show(a)
        #expect(t.shown == [a, c] && t.active == 0)   // ya visible: solo foco
        t.show(b)
        #expect(t.shown == [b, c] && t.active == 0)   // oculta: ocupa el panel activo
    }

    @Test func dropOnRightAndLeftSplitsWithPreviousTab() {
        var (t, a, b, c) = three()
        let r1 = t.drop(a, on: .right)
        #expect(r1)
        #expect(t.shown == [c, a] && t.active == 1 && t.isSplit)
        var u = three().0
        let r2 = u.drop(b, on: .left)
        #expect(r2)
        #expect(u.shown == [b, c] && u.active == 0)
        #expect(t.order == [a, b, c])         // nada se cierra
    }

    @Test func dropOfOnlyShownTabDoesNothing() {
        var (t, _, _, c) = three()
        #expect(!t.canDrop(c, on: .left))
        let r3 = t.drop(c, on: .left)
        #expect(!r3)
        let r4 = t.drop(99, on: .left)
        #expect(!r4)
        #expect(t.shown == [c] && !t.isSplit)
    }

    @Test func dropWhileSplitReplacesOrSwaps() {
        var (t, a, b, c) = three()
        t.drop(a, on: .left)                  // a | c
        #expect(t.shown == [a, c])
        let r5 = t.drop(b, on: .right)
        #expect(r5)        // a | b, c queda abierta
        #expect(t.shown == [a, b] && t.order == [a, b, c] && t.active == 1)
        let r6 = t.drop(b, on: .left)
        #expect(r6)         // ya estaba en el otro lado: se intercambian
        #expect(t.shown == [b, a] && t.active == 0)
        #expect(!t.canDrop(b, on: .left))     // ya está ahí
        #expect(t.canDrop(b, on: .right))
    }

    @Test func closeSideTurnsBothSidesIntoTabs() {
        var (t, a, b, c) = three()
        t.drop(a, on: .left)                  // a | c
        let r7 = t.closeSide(1)
        #expect(r7)
        #expect(t.shown == [a] && t.active == 0 && t.order == [a, b, c])
        let r8 = t.closeSide(0)
        #expect(!r8)              // sin división no hay nada que cerrar
        t.drop(c, on: .left); t.drop(b, on: .right)   // c | b
        let r9 = t.closeSide(0)
        #expect(r9)
        #expect(t.shown == [b] && t.order == [a, b, c])
    }

    @Test func unsplitKeepsActivePane() {
        var (t, a, _, c) = three()
        t.drop(a, on: .left)                  // a | c, activo a (izquierda)
        #expect(t.active == 0)
        let r10 = t.unsplit()
        #expect(r10)
        #expect(t.shown == [a] && t.order.contains(c))
        t.drop(c, on: .right); t.activateSlot(0)   // a | c con el foco a la izquierda: queda a
        let r11 = t.unsplit()
        #expect(r11 && t.shown == [a])
    }

    @Test func closingTabWhileSplitLeavesTheOtherAlone() {
        var (t, a, b, c) = three()
        t.drop(a, on: .left)                  // a | c
        t.close(c)
        #expect(t.shown == [a] && !t.isSplit && t.order == [a, b] && t.active == 0)
        var u = three().0
        let uc = u.activeTab!, ub = u.order[1]
        u.drop(ub, on: .left)                 // b | c
        u.close(ub)
        #expect(u.shown == [uc] && u.order.count == 2)
    }

    @Test func closingHiddenTabKeepsFocusOnSameTab() {
        var (t, a, b, c) = three()
        t.drop(a, on: .left)                  // a | c, activo 0
        t.activateSlot(1)
        t.close(b)
        #expect(t.shown == [a, c] && t.activeTab == c)
        t.close(a)                            // se cierra el izquierdo
        #expect(t.shown == [c] && t.active == 0)
    }

    @Test func closingSingleVisibleTabShowsNeighbour() {
        var (t, a, b, c) = three()
        t.show(b)
        t.close(b)
        #expect(t.shown == [c] && t.order == [a, c])     // la de la derecha
        t.close(c)
        #expect(t.shown == [a])                          // no hay derecha: la de la izquierda
        t.close(a)
        #expect(t.isEmpty && t.shown.isEmpty && t.activeTab == nil)
    }

    @Test func closeOthersKeepsOne() {
        var (t, a, _, c) = three()
        t.drop(a, on: .left)
        t.closeOthers(keeping: c)
        #expect(t.order == [c] && t.shown == [c] && !t.isSplit)
    }

    @Test func selectOffsetWrapsAndNumbersMapToOrder() {
        var (t, a, b, c) = three()
        t.select(offset: 1)
        #expect(t.activeTab == a)             // c -> a (en círculo)
        t.select(offset: -1)
        #expect(t.activeTab == c)
        let r12 = t.select(number: 2)
        #expect(r12 && t.activeTab == b)
        let r13 = t.select(number: 5)
        #expect(!r13)
        let r14 = t.select(number: 9)
        #expect(r14 && t.activeTab == c)     // ⌘9 = última
        let r15 = t.select(number: 0)
        #expect(!r15)
    }

    @Test func selectOffsetOntoVisibleOtherSideMovesFocusOnly() {
        var (t, a, b, c) = three()
        t.show(b); t.drop(c, on: .right)      // b | c
        t.activateSlot(0)
        t.select(offset: 1)
        #expect(t.shown == [b, c] && t.activeTab == c)
        _ = a
    }

    @Test func moveReordersOnly() {
        var (t, a, b, c) = three()
        t.move(a, toIndex: 3)
        #expect(t.order == [b, c, a])
        t.move(a, toIndex: 0)
        #expect(t.order == [a, b, c])
        t.move(c, toIndex: 1)
        #expect(t.order == [a, c, b])
        t.move(c, toIndex: 2)                 // mismo sitio
        #expect(t.order == [a, c, b])
        #expect(t.shown == [c])
    }

    @Test func duplicateOpensNextToSourceAndSplits() {
        var (t, a, b, c) = three()
        let d = t.add(after: c)
        #expect(t.order == [a, b, c, d] && t.shown == [c])
        let r16 = t.drop(d, on: .right)
        #expect(r16)
        #expect(t.shown == [c, d] && t.active == 1)
    }

    @Test func focusNextSlotAndActivate() {
        var (t, a, _, _) = three()
        t.focusNextSlot()
        #expect(t.active == 0)
        t.drop(a, on: .right)
        #expect(t.active == 1)
        t.focusNextSlot()
        #expect(t.active == 0)
        let r17 = t.activateSlot(0)
        let r18 = t.activateSlot(1)
        let r19 = t.activateSlot(2)
        #expect(!r17 && r18 && !r19)
    }

    @Test func pinnedTabStaysFirstAndCannotCloseOrMove() {
        var t = TabSet()
        let lib = t.addPinned()
        let again = t.addPinned()
        #expect(again == lib && t.order == [lib] && t.shown == [lib] && t.pinned == lib)
        let a = t.open(), b = t.open()
        #expect(t.order == [lib, a, b] && t.activeTab == b && t.documents == [a, b])
        t.close(lib)
        #expect(t.order == [lib, a, b])
        t.move(lib, toIndex: 3); #expect(t.order == [lib, a, b])
        t.move(b, toIndex: 0); #expect(t.order == [lib, b, a])          // nunca antes de la fija
        let extra = t.add(after: lib)
        #expect(t.order.first == lib && t.order.count == 4 && t.order[1] == extra)
    }

    @Test func numbersSkipThePinnedTab() {
        var t = TabSet()
        let lib = t.addPinned(), a = t.open(), b = t.open()
        let r1 = t.select(number: 1)
        #expect(r1 && t.activeTab == a)
        let r2 = t.select(number: 2)
        #expect(r2 && t.activeTab == b)
        let r3 = t.select(number: 3)
        #expect(!r3)
        let r9 = t.select(number: 9)
        #expect(r9 && t.activeTab == b)
        t.show(lib); #expect(t.activeTab == lib)
    }

    @Test func cyclingFromEitherEndToPinnedCollapsesSplit() {
        for offset in [-1, 1] {
            var t = TabSet()
            let lib = t.addPinned(), a = t.open(), b = t.open()
            #expect(!t.canDrop(lib, on: .right))
            let didSplit = t.drop(a, on: .left)
            #expect(didSplit)
            t.show(offset < 0 ? a : b)
            t.select(offset: offset)
            #expect(t.shown == [lib] && t.activeTab == lib)
            #expect(t.order == [lib, a, b])
            #expect(!t.canDrop(a, on: .left))
        }
    }

    @Test func closingTheLastDocumentShowsThePinnedTab() {
        var t = TabSet()
        let lib = t.addPinned(), a = t.open()
        t.close(a)
        #expect(t.order == [lib] && t.shown == [lib] && t.activeTab == lib)
        let b = t.open(), c = t.open()
        t.closeOthers(keeping: c)
        #expect(t.order == [lib, c] && t.shown == [c])
        _ = b
    }

    @Test func closedTabStackIsBoundedAndDeduplicated() {
        var s = ClosedTabStack(limit: 3)
        ["a", "b", "c", "d"].forEach { s.push($0) }
        #expect(s.paths == ["b", "c", "d"])
        s.push("b")
        #expect(s.paths == ["c", "d", "b"])
        #expect(s.pop() == "b" && s.pop(where: { $0 != "d" }) == "c" && s.isEmpty && s.pop() == nil)
    }
}
