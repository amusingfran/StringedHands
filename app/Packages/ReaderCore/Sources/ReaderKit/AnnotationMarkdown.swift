import Foundation

/// Enlaces profundos `reader://open?path=…&page=N&x=…&y=…` que abren el PDF en una coordenada exacta.
public enum DeepLink {
    public static func make(path: String, page: Int, x: Double = 0, y: Double = 0) -> URL? {
        var c = URLComponents(); c.scheme = "reader"; c.host = "open"
        c.queryItems = [URLQueryItem(name: "path", value: path), URLQueryItem(name: "page", value: String(page + 1)),
                        URLQueryItem(name: "x", value: String(Int(x))), URLQueryItem(name: "y", value: String(Int(y)))]
        return c.url
    }
    /// `page` devuelto en 0-based.
    public static func parse(_ url: URL) -> (path: String, location: Location)? {
        guard url.scheme == "reader", let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let path = c.queryItems?.first(where: { $0.name == "path" })?.value else { return nil }
        func num(_ n: String) -> Double? { c.queryItems?.first { $0.name == n }?.value.flatMap(Double.init) }
        return (path, Location(page: max(0, Int(num("page") ?? 1) - 1), x: num("x") ?? 0, y: num("y") ?? 0))
    }
}

public enum AnnotationMarkdown {
    public static func colorName(_ c: RGBA, bundle: Bundle? = nil) -> String {
        let named: [(String, RGBA)] = [("yellow", RGBA(1, 0.92, 0.2)), ("green", RGBA(0.3, 0.85, 0.35)),
            ("blue", RGBA(0.3, 0.6, 1)), ("pink", RGBA(1, 0.45, 0.7)), ("orange", RGBA(1, 0.6, 0.15)),
            ("red", RGBA(0.95, 0.25, 0.25)), ("purple", RGBA(0.65, 0.4, 0.95))]
        func d(_ a: RGBA, _ b: RGBA) -> Double { (a.r - b.r) * (a.r - b.r) + (a.g - b.g) * (a.g - b.g) + (a.b - b.b) * (a.b - b.b) }
        return L("color." + named.min { d($0.1, c) < d($1.1, c) }!.0, bundle: bundle)
    }

    /// Una sección por color (el color es la categoría semántica); dentro, orden de página. `snippet` da el texto subrayado.
    public static func render(title: String, path: String, records: [AnnotationRecord],
                              bundle: Bundle? = nil, snippet: (AnnotationRecord) -> String) -> String {
        var out = "# \(title)\n\n"
        let groups = Dictionary(grouping: records) { colorName($0.color, bundle: bundle) }
        for name in groups.keys.sorted() {
            out += "## \(name)\n\n"
            for r in groups[name]!.sorted(by: { ($0.page, -($0.boxes.first?.y ?? 0)) < ($1.page, -($1.boxes.first?.y ?? 0)) }) {
                let b = r.boxes.first
                let link = DeepLink.make(path: path, page: r.page, x: b?.x ?? 0, y: (b?.y ?? 0) + (b?.h ?? 0))?.absoluteString ?? ""
                let text = snippet(r).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                var line = "- [\(L("md.pageShort", r.page + 1, bundle: bundle))](\(link))"
                if !text.isEmpty { line += " > \(text)" }
                out += line + "\n"
                if r.kind == .note, !r.text.isEmpty { out += "  - \(L("md.note", bundle: bundle)): \(r.text.replacingOccurrences(of: "\n", with: " "))\n" }
            }
            out += "\n"
        }
        return out
    }
}
