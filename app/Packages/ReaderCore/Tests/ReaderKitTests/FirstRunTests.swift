import Testing
import Foundation
import CoreGraphics
import ReaderKit

@Suite struct FirstRunTests {
    @Test func firstRunGateFiresOnce() {
        let name = "test-\(UUID().uuidString)"; let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let gate = FirstRunGate(defaults: d)
        #expect(!gate.hasShown)
        #expect(gate.consume() == true)
        #expect(gate.consume() == false)
        #expect(FirstRunGate(defaults: d).consume() == false)         // también tras "reiniciar"
        #expect(FirstRunGate(key: "otra", defaults: d).consume() == true)
    }
}
