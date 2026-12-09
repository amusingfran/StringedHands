import Testing
import Foundation
import CoreGraphics
import ReaderKit

@Suite struct CoreTests {
    @Test func zoomStepsAndClamp() {
        var z = ZoomModel(scale: 1.0)
        z.zoomIn(); #expect(z.scale == 1.25)
        z.zoomOut(); z.zoomOut(); #expect(z.scale == 0.75)
        z.set(100); #expect(z.scale == 6.0)
        z.zoomIn(); #expect(z.scale == 6.0)
        z.set(0.01); #expect(z.scale == 0.25)
    }

    @Test func searchCursorWraps() {
        var c = SearchCursor(count: 3)
        #expect(c.index == 0)
        #expect(c.next() == 1); #expect(c.next() == 2); #expect(c.next() == 0)
        #expect(c.previous() == 2)
        var e = SearchCursor(count: 0)
        #expect(e.next() == nil); #expect(e.index == nil)
    }

    @Test func searchStartsNearCurrentPageAndFormatsStatus() {
        let es = Loc.bundle(lang: "es")
        #expect(SearchCursor.firstIndex(onOrAfterPage: 5, resultPages: [1, 3, 7, 9]) == 2)
        #expect(SearchCursor.firstIndex(onOrAfterPage: 7, resultPages: [1, 3, 7, 9]) == 2)
        #expect(SearchCursor.firstIndex(onOrAfterPage: 20, resultPages: [1, 3]) == 0)      // vuelve al principio
        #expect(SearchCursor.firstIndex(onOrAfterPage: 0, resultPages: []) == nil)
        #expect(SearchCursor(count: 5, startingAt: 99).index == 4)
        #expect(SearchCursor(count: 0, startingAt: 2).index == nil)
        #expect(SearchStatus.text(query: "", searching: false, index: nil, count: 0, bundle: es) == "")
        #expect(SearchStatus.text(query: "ec", searching: true, index: nil, count: 0, bundle: es) == "Buscando…")
        #expect(SearchStatus.text(query: "ec", searching: true, index: nil, count: 12, bundle: es) == "Buscando… 12")
        #expect(SearchStatus.text(query: "ec", searching: false, index: nil, count: 0, bundle: es) == "Sin coincidencias")
        #expect(SearchStatus.text(query: "ec", searching: false, index: 2, count: 27, bundle: es) == "3 de 27")
    }
}
