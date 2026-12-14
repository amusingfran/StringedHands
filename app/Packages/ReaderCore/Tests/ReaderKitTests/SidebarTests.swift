import Testing
import Foundation
import ReaderKit

@Suite struct SidebarTests {
    @Test func initialModeRules() {
        #expect(SidebarPreferences.availableModes(hasOutline: false) == [.thumbnails, .annotations])
        #expect(SidebarPreferences.availableModes(hasOutline: true).contains(.outline))
        #expect(SidebarPreferences.initialMode(stored: nil, hasOutline: true) == .outline)
        #expect(SidebarPreferences.initialMode(stored: nil, hasOutline: false) == .thumbnails)
        #expect(SidebarPreferences.initialMode(stored: .thumbnails, hasOutline: true) == .thumbnails)
        #expect(SidebarPreferences.initialMode(stored: .outline, hasOutline: false) == .thumbnails)   // no index, nothing to show
        #expect(SidebarPreferences.initialMode(stored: .outline, hasOutline: true) == .outline)
    }

    @Test func modePersists() {
        let name = "test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let p = SidebarPreferences(defaults: d)
        #expect(p.stored == nil)
        p.stored = .thumbnails
        #expect(SidebarPreferences(defaults: d).stored == .thumbnails)
        d.set("basura", forKey: "sidebarMode")
        #expect(SidebarPreferences(defaults: d).stored == nil)                // an invalid value is ignored
    }
}
