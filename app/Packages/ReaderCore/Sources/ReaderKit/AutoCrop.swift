import Foundation

/// Autorrecorte de márgenes. Se muestrea un puñado de páginas (miniatura en gris de ~200 px), se halla el
/// rectángulo con contenido de cada una y se unen con bordes robustos (percentil) para que el recorte sea
/// estable entre páginas. Pares e impares por separado: en los libros los márgenes van en espejo.
public enum AutoCrop {
    /// Une rectángulos recortando `trim` (fracción) de valores extremos en cada borde, para ignorar páginas atípicas
    /// (portadas, figuras a sangre) sin que decidan el recorte de todo el documento.
    public static func robustUnion(_ rects: [CGRect], trim: Double = 0.08) -> CGRect? {
        guard !rects.isEmpty else { return nil }
        func pick(_ v: [CGFloat], low: Bool) -> CGFloat {
            let s = v.sorted(); let k = min(Int(Double(s.count) * trim), (s.count - 1) / 2)
            return low ? s[k] : s[s.count - 1 - k]
        }
        let x0 = pick(rects.map(\.minX), low: true), x1 = pick(rects.map(\.maxX), low: false)
        let y0 = pick(rects.map(\.minY), low: true), y1 = pick(rects.map(\.maxY), low: false)
        guard x1 > x0, y1 > y0 else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    public struct Result: Equatable, Sendable {
        public var even: CGRect, odd: CGRect      // índice de página 0-based: pares = 0, 2, 4…
        public init(even: CGRect, odd: CGRect) { self.even = even; self.odd = odd }
        public func rect(forPage i: Int) -> CGRect { i % 2 == 0 ? even : odd }
    }
}

/// Estado de lectura de un documento (posición y zoom), para retomar donde se dejó.
public struct SessionState: Codable, Equatable, Sendable {
    public var page: Int, x: Double, y: Double
    public var scale: Double?          // nil = ajustar al ancho
    public var autoCrop: Bool
    public var pageCount: Int?         // para el progreso en la biblioteca (opcional, JSON antiguo sin él)
    public var lastOpened: Date?       // última vez que se guardó/abrió (opcional)
    public init(page: Int, x: Double, y: Double, scale: Double?, autoCrop: Bool, pageCount: Int? = nil, lastOpened: Date? = nil) {
        self.page = page; self.x = x; self.y = y; self.scale = scale; self.autoCrop = autoCrop
        self.pageCount = pageCount; self.lastOpened = lastOpened
    }
}

public struct SessionStore {
    private let url: URL
    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reader/session", isDirectory: true)
    }
    public init(directory: URL = SessionStore.defaultDirectory, documentID: String) {
        url = directory.appendingPathComponent("\(documentID).json")
    }
    public func load() -> SessionState? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SessionState.self, from: d)
    }
    public func save(_ s: SessionState) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) }
    }
}
