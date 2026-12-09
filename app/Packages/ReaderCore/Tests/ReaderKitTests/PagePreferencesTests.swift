import Testing
import Foundation
import CoreGraphics
import ReaderKit

@Suite struct PagePreferencesTests {
    @Test func preferencePersistsAndToggles() {
        let name = "test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let p = PagePreferences(defaults: d)
        #expect(p.darkPages == false)
        #expect(p.toggleDarkPages() == true)
        #expect(PagePreferences(defaults: d).darkPages == true)       // "recuerda" entre ejecuciones
        #expect(p.toggleDarkPages() == false)
    }
}

@Suite struct PageToneTests {
    func defaults() -> UserDefaults { UserDefaults(suiteName: "tone-\(UUID().uuidString)")! }

    @Test func migratesFromOldBool() {
        let d = defaults(); d.set(true, forKey: "darkPages")
        #expect(PagePreferences(defaults: d).tone == .dark)
        #expect(PagePreferences(defaults: defaults()).tone == .normal)
    }

    @Test func cycleAndCompatibility() {
        let p = PagePreferences(defaults: defaults())
        #expect(p.cycleTone() == .sepia && p.darkPages == false)
        #expect(p.toggleDarkPages() == true && p.tone == .dark)
        #expect(p.cycleTone() == .normal)
        p.tone = .sepia; p.darkPages = false
        #expect(p.tone == .normal)
    }
}
