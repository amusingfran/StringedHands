import Foundation
import Testing
@testable import StringHubUI

/// Takes keep their piece and tempo in the file name; reading it back must round-trip.
@MainActor @Suite struct TakeNameTests {
    @Test func roundTrip() throws {
        let at = try #require(SessionStore.takeStamp.date(from: "2026-12-08 14.05.10"))
        let name = SessionStore.takeName(at: at, resource: "Lesson · Legato", bpm: 120)
        #expect(name == "2026-12-08 14.05.10 · Lesson · Legato · 120 bpm.wav")
        let p = try #require(SessionStore.parseTake(name))
        #expect(p.at == at && p.resource == "Lesson · Legato" && p.bpm == 120)
    }

    @Test func olderAndForeignNames() {
        #expect(SessionStore.parseTake("2026-12-08 13.05.31 · Etude in 7-8.wav")?.resource == "Etude in 7-8")
        #expect(SessionStore.parseTake("2026-12-08 13.05.31.wav")?.resource == nil)
        #expect(SessionStore.parseTake("my take.wav") == nil)
    }
}
