import Testing
import Foundation
import ReaderKit

/// El catálogo `Localizable.xcstrings` es la fuente: cada clave debe tener inglés y español, con los mismos
/// especificadores de formato, y cada `L("clave")` del código debe existir.
@Suite struct LocalizationTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// clave → idioma → textos (una sola cadena, o las variantes de plural).
    static func catalog() throws -> [String: [String: [String]]] {
        let data = try Data(contentsOf: root.appendingPathComponent("Sources/ReaderKit/Resources/Localizable.xcstrings"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: [String: Any]])
        var out: [String: [String: [String]]] = [:]
        for (key, entry) in strings {
            let locs = (entry["localizations"] as? [String: [String: Any]]) ?? [:]
            for (lang, body) in locs {
                if let unit = body["stringUnit"] as? [String: Any], let v = unit["value"] as? String { out[key, default: [:]][lang] = [v] }
                if let plural = (body["variations"] as? [String: Any])?["plural"] as? [String: [String: Any]] {
                    out[key, default: [:]][lang] = plural.values.compactMap { ($0["stringUnit"] as? [String: Any])?["value"] as? String }
                }
            }
        }
        return out
    }

    /// Especificadores de formato de una cadena, ordenados (%@, %lld, %1$@ → "@", "lld"…).
    static func specs(_ s: String) -> [String] {
        let re = try! NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:ll|l)?[@dDsfu]")
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range).replacingOccurrences(of: #"%\d+\$"#, with: "%", options: .regularExpression) }.sorted()
    }

    @Test func everyKeyHasEnglishAndSpanish() throws {
        let cat = try Self.catalog()
        #expect(cat.count > 100)
        for (key, langs) in cat {
            for lang in Loc.languages {
                let vals = langs[lang] ?? []
                #expect(!vals.isEmpty && !vals.contains(where: \.isEmpty), "falta «\(lang)» en \(key)")
            }
        }
    }

    @Test func formatSpecifiersMatchBetweenLanguages() throws {
        for (key, langs) in try Self.catalog() {
            guard let en = langs["en"], let es = langs["es"] else { continue }
            let a = Set(en.map(Self.specs)), b = Set(es.map(Self.specs))
            #expect(a == b, "especificadores distintos en \(key)")
        }
    }

    @Test func everyKeyUsedInSourcesExists() throws {
        let cat = try Self.catalog()
        let re = try NSRegularExpression(pattern: #"\bL\("([A-Za-z0-9_.]+)""#)
        var used = Set<String>()
        // StringHub: ReaderApp is not copied, so only the two library targets are scanned.
        for dir in ["Sources/ReaderKit", "Sources/ReaderPDF"] {
            let files = FileManager.default.enumerator(at: Self.root.appendingPathComponent(dir), includingPropertiesForKeys: nil)!
            for case let u as URL in files where u.pathExtension == "swift" {
                let t = try String(contentsOf: u, encoding: .utf8), ns = t as NSString
                for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) { used.insert(ns.substring(with: m.range(at: 1))) }
            }
        }
        #expect(used.count >= 15)
        // Claves construidas en tiempo de ejecución ("sort.\(raw)", "color.x"): se comprueban por prefijo.
        let missing = used.filter { u in cat[u] == nil && !cat.keys.contains(where: { $0.hasPrefix(u) }) }
        #expect(missing.isEmpty, "claves sin catálogo: \(missing.sorted())")
    }

    @Test func bundleResolvesBothLanguagesAndPlurals() {
        let en = Loc.bundle(lang: "en"), es = Loc.bundle(lang: "es")
        #expect(L("search.none", bundle: en) == "No matches" && L("search.none", bundle: es) == "Sin coincidencias")
        #expect(L("lib.docCount", 1, bundle: en) == "1 document" && L("lib.docCount", 3, bundle: en) == "3 documents")
        #expect(L("lib.docCount", 1, bundle: es) == "1 documento" && L("lib.docCount", 3, bundle: es) == "3 documentos")
        #expect(L("search.position", 3, 27, bundle: es) == "3 de 27" && L("search.position", 3, 27, bundle: en) == "3 of 27")
        #expect(L("menu.quit", Loc.appName, bundle: es) == "Salir de \(Loc.appName)")
        #expect(L("no.such.key", bundle: en) == "no.such.key")        // una clave ausente se ve (no se oculta)
    }
}
