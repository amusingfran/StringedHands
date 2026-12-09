import Foundation

/// Navegación circular sobre N resultados de búsqueda.
public struct SearchCursor: Equatable {
    public private(set) var count: Int
    public private(set) var index: Int?

    public init(count: Int) {
        self.count = count
        self.index = count > 0 ? 0 : nil
    }

    /// Empieza en un resultado concreto (se acota al rango válido).
    public init(count: Int, startingAt index: Int) {
        self.count = count
        self.index = count > 0 ? min(max(index, 0), count - 1) : nil
    }

    /// Primer resultado en la página `page` o posterior (con vuelta al principio): para abrir la búsqueda
    /// cerca de donde estás leyendo en vez de saltar siempre al principio del documento.
    public static func firstIndex(onOrAfterPage page: Int, resultPages: [Int]) -> Int? {
        guard !resultPages.isEmpty else { return nil }
        return resultPages.firstIndex { $0 >= page } ?? 0
    }

    public mutating func next() -> Int? {
        guard count > 0 else { return nil }
        index = ((index ?? -1) + 1) % count
        return index
    }

    public mutating func previous() -> Int? {
        guard count > 0 else { return nil }
        index = ((index ?? 0) - 1 + count) % count
        return index
    }
}

/// Texto de estado de la búsqueda ("3 de 27", "Buscando…", "Sin coincidencias").
public enum SearchStatus {
    public static func text(query: String, searching: Bool, index: Int?, count: Int, bundle: Bundle? = nil) -> String {
        guard !query.isEmpty else { return "" }
        if searching { return count == 0 ? L("search.searching", bundle: bundle) : L("search.searchingCount", count, bundle: bundle) }
        guard count > 0 else { return L("search.none", bundle: bundle) }
        return L("search.position", (index ?? 0) + 1, count, bundle: bundle)
    }
}
