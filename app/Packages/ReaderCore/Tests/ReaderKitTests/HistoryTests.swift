import Testing
import ReaderKit

@Suite struct HistoryTests {
    let a = Location(page: 1), b = Location(page: 10), c = Location(page: 20)

    @Test func backAndForward() {
        var h = JumpHistory()
        h.recordJump(from: a)           // a -> b
        h.recordJump(from: b)           // b -> c
        #expect(h.goBack(from: c) == b)
        #expect(h.goBack(from: b) == a)
        #expect(h.goBack(from: a) == nil)
        #expect(h.goForward(from: a) == b)
        #expect(h.goForward(from: b) == c)
        #expect(h.goForward(from: c) == nil)
    }

    @Test func newJumpClearsForward() {
        var h = JumpHistory()
        h.recordJump(from: a)
        _ = h.goBack(from: b)
        #expect(h.canGoForward)
        h.recordJump(from: a)
        #expect(!h.canGoForward)
    }

    @Test func duplicateOriginIgnoredAndLimitEnforced() {
        var h = JumpHistory(limit: 3)
        h.recordJump(from: a); h.recordJump(from: a)
        #expect(h.back.count == 1)
        for p in 2...10 { h.recordJump(from: Location(page: p)) }
        #expect(h.back.count == 3)
        #expect(h.back.last == Location(page: 10))
    }

    @Test func scrollDetectorOnlyFiresBeyondThreshold() {
        var d = ScrollJumpDetector(threshold: 3)
        #expect(d.settled(at: Location(page: 0)) == nil)      // primer ancla
        #expect(d.settled(at: Location(page: 3)) == nil)      // distancia 3: no
        #expect(d.settled(at: Location(page: 7)) == Location(page: 3)) // distance 4: yes
        d.reset(to: Location(page: 50))
        #expect(d.settled(at: Location(page: 51)) == nil)
    }
}
