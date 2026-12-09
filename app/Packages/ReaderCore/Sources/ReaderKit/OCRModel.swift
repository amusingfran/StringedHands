import Foundation
import CoreGraphics

// OCR opcional bajo demanda (decisión D6): solo Foundation y CoreGraphics. El motor (Vision) vive en ReaderPDF.

/// Una línea reconocida. El rectángulo está en espacio de página PDF sin girar y absoluto (el de PDFKit), origen abajo-izquierda.
public struct OCRLine: Codable, Equatable, Sendable {
    public var text: String
    public var x: Double, y: Double, w: Double, h: Double
    public var confidence: Float
    public init(text: String, rect: CGRect, confidence: Float) {
        self.text = text; x = rect.minX; y = rect.minY; w = rect.width; h = rect.height; self.confidence = confidence
    }
    public var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

/// Resultado de una página, tal como se guarda en `ocr/<documentID>/<página>.json`.
public struct OCRPage: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version: Int
    public var page: Int
    public var lines: [OCRLine]
    public init(page: Int, lines: [OCRLine], version: Int = OCRPage.currentVersion) { self.version = version; self.page = page; self.lines = lines }
}

/// Coincidencia de una búsqueda dentro de una línea.
public struct OCRMatch: Equatable, Sendable {
    public var lineIndex: Int
    public var rect: CGRect
}

public enum OCRText {
    /// Minúsculas y sin diacríticos (para comparar).
    public static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// Coincidencias de `query` (sin distinguir mayúsculas ni acentos) dentro de cada línea. El rectángulo es la parte de la
    /// línea proporcional a los caracteres coincidentes (Vision da una caja por línea, no por letra). No cruza saltos de línea.
    public static func matches(in lines: [OCRLine], query: String) -> [OCRMatch] {
        let q = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !q.isEmpty else { return [] }
        var out: [OCRMatch] = []
        for (i, line) in lines.enumerated() {
            let t = fold(line.text)
            let n = t.count
            guard n >= q.count, n > 0 else { continue }
            var from = t.startIndex
            while from < t.endIndex, let r = t.range(of: q, range: from..<t.endIndex) {
                let lo = t.distance(from: t.startIndex, to: r.lowerBound), hi = t.distance(from: t.startIndex, to: r.upperBound)
                let rect = CGRect(x: line.x + line.w * Double(lo) / Double(n), y: line.y,
                                  width: max(line.w * Double(hi - lo) / Double(n), 1), height: line.h)
                out.append(OCRMatch(lineIndex: i, rect: rect))
                from = r.upperBound
            }
        }
        return out
    }

    /// Líneas en orden de lectura: de arriba abajo; a igual altura (misma línea visual), de izquierda a derecha.
    public static func readingOrder(_ lines: [OCRLine]) -> [OCRLine] {
        lines.sorted { a, b in
            let tol = 0.5 * min(a.h, b.h)
            if abs((a.y + a.h) - (b.y + b.h)) > tol { return a.y + a.h > b.y + b.h }
            return a.x < b.x
        }
    }

    /// Líneas que toca el rectángulo: cubre al menos el 30 % de su altura y algo de su anchura.
    public static func lines(intersecting rect: CGRect, in lines: [OCRLine]) -> [OCRLine] {
        let hit = lines.filter { l in
            let i = l.rect.intersection(rect)
            return !i.isNull && i.width > 1 && i.height >= 0.3 * l.h
        }
        return readingOrder(hit)
    }

    /// Texto de las líneas que toca el rectángulo, unido como un párrafo (guiones de fin de línea resueltos).
    public static func text(in rect: CGRect, lines: [OCRLine]) -> String {
        ReflowBuilder.joinLines(Self.lines(intersecting: rect, in: lines).map(\.text))
    }

    /// Rectángulo que envuelve a las líneas (nil si no hay).
    public static func union(_ lines: [OCRLine]) -> CGRect? {
        let u = lines.map(\.rect).reduce(CGRect.null) { $0.union($1) }
        return u.isNull ? nil : u
    }

    /// Párrafos de una página reconocida: las líneas se ordenan de arriba abajo y un hueco vertical mayor que
    /// 0,7 veces la altura de línea típica abre párrafo nuevo. Se descartan números de página sueltos y cabeceras/pies
    /// cortos en los márgenes (7 % superior, 5 % inferior de `pageRect`). Las líneas con confianza menor que `minConfidence`
    /// (ecuaciones) y sus etiquetas se agrupan en recortes de la página, no en texto. Una sola columna.
    public static func blocks(lines: [OCRLine], pageRect: CGRect?, minConfidence: Float = 0.6) -> [ReflowBlock] {
        var ls = readingOrder(lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        if let pr = pageRect, pr.height > 0 {
            ls = ls.filter { l in
                let t = l.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if (1...4).contains(t.count), t.allSatisfy({ $0.isASCII && $0.isNumber }) { return false }
                let mid = l.y + l.h / 2
                let inMargin = mid > pr.maxY - 0.07 * pr.height || mid < pr.minY + 0.05 * pr.height
                return !(inMargin && t.count < 100)
            }
        }
        guard !ls.isEmpty else { return [] }
        let hs = ls.map(\.h).sorted()
        let body = hs[hs.count / 2]
        // Líneas dudosas (ecuaciones, símbolos): confianza baja, o una etiqueta «(3.2.1)» a la altura de una de ellas
        let tag = try! Regex(#"^\(\d+(?:\.\d+)*[a-z]?\)$"#)
        let low = ls.map { $0.confidence < minConfidence }
        var isLow = low
        for (i, l) in ls.enumerated() where !low[i] && l.text.trimmingCharacters(in: .whitespaces).wholeMatch(of: tag) != nil {
            let mid = l.y + l.h / 2
            if ls.indices.contains(where: { low[$0] && ls[$0].y <= mid && mid <= ls[$0].y + ls[$0].h }) { isLow[i] = true }
        }
        var out: [ReflowBlock] = []
        var para: [String] = []
        var group: [OCRLine] = []
        func close() {
            let s = ReflowBuilder.joinLines(para)
            if !s.isEmpty { out.append(.paragraph(s)) }
            para = []
        }
        func closeGroup() {
            guard let u = union(group) else { return }
            let padY = 0.4 * body
            out.append(.crop(x: u.minX - 4, y: u.minY - padY, width: u.width + 8, height: u.height + 2 * padY))
            group = []
        }
        var prevBottom: Double?
        for (i, l) in ls.enumerated() {
            if isLow[i] {
                close()
                if let g = group.map(\.y).min(), g - (l.y + l.h) > 0.8 * body { closeGroup() }
                group.append(l)
            } else {
                closeGroup()
                if let pb = prevBottom, pb - (l.y + l.h) > 0.7 * body { close() }
                para.append(l.text)
            }
            prevBottom = l.y
        }
        close(); closeGroup()
        return out
    }
}

/// Política de la caché de disco: tope total y qué carpetas de libro borrar (las modificadas hace más tiempo primero).
public enum OCRCachePolicy {
    public struct Folder: Equatable, Sendable {
        public var name: String, bytes: Int, modified: Date
        public init(name: String, bytes: Int, modified: Date) { self.name = name; self.bytes = bytes; self.modified = modified }
    }
    public static let capBytes = 200 * 1024 * 1024
    public static let targetBytes = 150 * 1024 * 1024

    /// Carpetas a borrar para volver por debajo de `target` si el total supera `cap`; `keep` (el libro abierto) se salva el último.
    public static func foldersToDelete(_ folders: [Folder], cap: Int = capBytes, target: Int = targetBytes, keep: String? = nil) -> [String] {
        var total = folders.reduce(0) { $0 + $1.bytes }
        guard total > cap else { return [] }
        var out: [String] = []
        for f in folders.sorted(by: { a, b in
            if (a.name == keep) != (b.name == keep) { return b.name == keep }
            return a.modified < b.modified
        }) {
            if total <= target { break }
            out.append(f.name); total -= f.bytes
        }
        return out
    }
}

/// LRU pequeña (páginas recientes en memoria).
public struct OCRMemoryLRU: Sendable {
    public let capacity: Int
    public private(set) var order: [Int] = []
    private var items: [Int: [OCRLine]] = [:]
    public init(capacity: Int = 5) { self.capacity = max(1, capacity) }
    public mutating func get(_ page: Int) -> [OCRLine]? {
        guard let v = items[page] else { return nil }
        order.removeAll { $0 == page }; order.append(page)
        return v
    }
    public mutating func put(_ page: Int, _ lines: [OCRLine]) {
        items[page] = lines
        order.removeAll { $0 == page }; order.append(page)
        while order.count > capacity { items.removeValue(forKey: order.removeFirst()) }
    }
    public mutating func removeAll() { order = []; items = [:] }
}

/// Mensaje de una línea del ayudante `readerocr` (stdout). `warming`/`ready`: preparación de Vision al arrancar;
/// `start N`/`done N`/`fail N`: una petición (página en base 0).
public enum OCRHelperMessage: Equatable, Sendable {
    case warming, ready
    case start(Int), done(Int), fail(Int)

    public static func parse(_ line: String) -> OCRHelperMessage? {
        let f = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        switch (f.first, f.count) {
        case ("warming", 1): return .warming
        case ("ready", 1): return .ready
        case ("start", 2): return Int(f[1]).map { .start($0) }
        case ("done", 2): return Int(f[1]).map { .done($0) }
        case ("fail", 2): return Int(f[1]).map { .fail($0) }
        default: return nil
        }
    }
    public var line: String {
        switch self {
        case .warming: return "warming"
        case .ready: return "ready"
        case .start(let n): return "start \(n)"
        case .done(let n): return "done \(n)"
        case .fail(let n): return "fail \(n)"
        }
    }
}

/// Lo que la interfaz muestra del OCR: preparando Vision, reconociendo una página o nada.
public enum OCRPhase: Equatable, Sendable {
    case idle, warming
    case recognizing(Int)

    /// Fase tras un mensaje del ayudante.
    public func after(_ m: OCRHelperMessage) -> OCRPhase {
        switch m {
        case .warming: return .warming
        case .ready, .done, .fail: return .idle
        case .start(let n): return .recognizing(n)
        }
    }
}
