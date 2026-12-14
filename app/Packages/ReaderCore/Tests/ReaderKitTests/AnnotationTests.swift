import Testing
import Foundation
import CoreGraphics
import ReaderKit

@Suite struct AnnotationTests {
    func tmp() -> URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ann-\(UUID().uuidString)") }

    @Test func settingsDefaultsPersistAndRecentCap() {
        let name = "test-\(UUID().uuidString)"; let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let store = AnnotationSettingsStore(defaults: d)
        var s = store.load()
        #expect(s.color(for: .highlight).a == 0.5)
        s.setColor(RGBA(0.2, 0.9, 0.4, 0.3), for: .underline)
        for i in 0..<12 { s.pushRecent(RGBA(Double(i) / 20, 0, 0)) }
        s.pushRecent(RGBA(0.1, 0, 0, 0.4))                          // mismo tono que uno existente: no duplica
        store.save(s)
        let back = store.load()
        #expect(back.color(for: .underline) == RGBA(0.2, 0.9, 0.4, 0.3))
        #expect(back.recent.count == AnnotationSettings.recentLimit)
        #expect(back.recent.first?.r == 0.1)
        #expect(RGBA(1, 1, 1, 0).withOpacity(0).a == 0.05)           // la opacidad nunca llega a invisible
    }

    @Test func favoritesAddDedupeRemoveCapAndPersist() throws {
        var s = AnnotationSettings.defaults
        let first = s.addFavorite(RGBA(0.1, 0.2, 0.3, 0.4))
        let dup = s.addFavorite(RGBA(0.1, 0.2, 0.3, 1))                   // mismo tono (otra opacidad): no duplica
        #expect(first && !dup)
        #expect(s.isFavorite(RGBA(0.1, 0.2, 0.3, 0.9)))
        #expect(s.favorites.first?.a == 1)                                // se guarda sin opacidad
        let second = s.addFavorite(RGBA(0.9, 0.1, 0.1))
        #expect(second && s.favorites.first?.r == 0.9)                    // el nuevo va primero
        s.removeFavorite(RGBA(0.1, 0.2, 0.3)); #expect(s.favorites.count == 1)
        for i in 0..<40 { s.addFavorite(RGBA(Double(i) / 50, 0.5, 0.5)) }
        #expect(s.favorites.count == AnnotationSettings.favoriteLimit)    // tope
        let name = "test-\(UUID().uuidString)"; let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        AnnotationSettingsStore(defaults: d).save(s)
        #expect(AnnotationSettingsStore(defaults: d).load().favorites == s.favorites)
    }

    @Test func settingsSavedBeforeFavoritesStillLoad() throws {
        // JSON from an earlier version: without the "favorites" key.
        let old = #"{"colors":{"highlight":{"r":1,"g":0.9,"b":0,"a":0.5}},"recent":[{"r":0,"g":0,"b":1,"a":1}]}"#
        let s = try JSONDecoder().decode(AnnotationSettings.self, from: Data(old.utf8))
        #expect(s.favorites.isEmpty && s.recent.count == 1)
        #expect(s.color(for: .highlight).a == 0.5)
        let name = "test-\(UUID().uuidString)"; let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        d.set(Data(old.utf8), forKey: "annotationSettings")
        #expect(AnnotationSettingsStore(defaults: d).load().recent.count == 1)    // does not fall back to the defaults
    }

    @Test func storePersistsAndMergesAcrossInstances() {
        let dir = tmp()
        var a = AnnotationStore(directory: dir, documentID: "d")
        var b = AnnotationStore(directory: dir, documentID: "d")     // otra ventana
        let r1 = AnnotationRecord(kind: .highlight, page: 0, boxes: [CGRect(x: 1, y: 2, width: 3, height: 4)], color: RGBA(1, 1, 0, 0.5))
        let r2 = AnnotationRecord(kind: .note, page: 1, boxes: [CGRect(x: 5, y: 5, width: 20, height: 20)], color: RGBA(1, 0.8, 0), text: "hola")
        a.add(r1); b.add(r2)                                          // b no debe pisar a r1
        #expect(AnnotationStore(directory: dir, documentID: "d").records.count == 2)
        a.update(id: r2.id) { $0.text = "editada" }
        #expect(AnnotationStore(directory: dir, documentID: "d").record(id: r2.id)?.text == "editada")
        b.remove(id: r1.id)
        #expect(AnnotationStore(directory: dir, documentID: "d").records.map(\.id) == [r2.id])
    }
}
