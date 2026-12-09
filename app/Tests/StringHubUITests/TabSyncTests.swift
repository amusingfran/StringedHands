import Foundation
import Testing
@testable import StringHubUI

struct TabSyncTests {
    @Test func syncFileRoundTrips() {
        let f = SyncFile(audio: "Audio/Book/Track 01.mp3", points: [SyncPoint(bar: 1, time: 3.25), SyncPoint(bar: 5, time: 71.8)])
        #expect(SyncFile.parse(f.text) == f)
        #expect(f.text.contains("- bar 5 · 1:11.80"))
        #expect(SyncFile.url(forTab: URL(fileURLWithPath: "/g/Tabs/Drift.gpx")).lastPathComponent == "Drift.sync.md")
    }

    @Test func pointsStayMonotonic() {
        let pts = SyncFile.normalised([SyncPoint(bar: 3, time: 5), SyncPoint(bar: 1, time: 1), SyncPoint(bar: 2, time: 0.5), SyncPoint(bar: 4, time: 7)])
        #expect(pts.map(\.bar) == [1, 3, 4])
    }

    @Test func mapIsPiecewiseLinearBothWays() {
        // Score bars at 0, 2, 4 s; the recording starts 1 s late and slows down in the second bar.
        let m = SyncMap(pairs: [(0, 1), (2, 3), (4, 7)])
        #expect(m.audio(1) == 2)
        #expect(m.audio(3) == 5)
        #expect(m.score(5) == 3)
        #expect(m.audio(5) == 9)      // past the last point: the last segment's tempo
        #expect(SyncMap(pairs: [(0, 2.5)]).audio(4) == 6.5)
        #expect(SyncMap(pairs: []).score(4) == 4)
    }
}
