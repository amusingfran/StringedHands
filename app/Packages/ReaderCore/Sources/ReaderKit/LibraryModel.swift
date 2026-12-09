import Foundation
import CoreGraphics

// Lógica pura de la página de biblioteca: seguir leyendo, diferencias entre listas, medidas de la cuadrícula,
// color determinista de las portadas tipográficas, cuenta de notas y progreso de lectura en caché.

extension LibraryQuery {
    /// Los `limit` libros empezados y sin terminar abiertos más recientemente (independiente de la búsqueda y el filtro).
    public static func continueReading(_ items: [LibraryItem], limit: Int = 5) -> [LibraryItem] {
        Array(items.filter { $0.isInProgress && $0.lastOpened != nil }
            .sorted { ($0.lastOpened ?? .distantPast) > ($1.lastOpened ?? .distantPast) }
            .prefix(limit))
    }
}

/// Cambios entre dos listas de elementos identificados por ruta, en el sentido de `performBatchUpdates`:
/// `deletes` y el origen de `moves` son índices antiguos; `inserts` y el destino de `moves`, índices nuevos.
/// `changed` (índices nuevos) son elementos que siguen ahí con otro contenido: se reconfiguran sin recrear su celda.
public struct LibraryDiff: Equatable, Sendable {
    public var deletes: [Int] = [], inserts: [Int] = [], changed: [Int] = []
    public var moves: [(from: Int, to: Int)] = []
    public static func == (a: LibraryDiff, b: LibraryDiff) -> Bool {
        a.deletes == b.deletes && a.inserts == b.inserts && a.changed == b.changed
            && a.moves.map { [$0.from, $0.to] } == b.moves.map { [$0.from, $0.to] }
    }
    public var isEmpty: Bool { deletes.isEmpty && inserts.isEmpty && moves.isEmpty && changed.isEmpty }
    /// Cuántas celdas se crean, borran o mueven.
    public var structuralCount: Int { deletes.count + inserts.count + moves.count }

    public static func compute(old: [LibraryItem], new: [LibraryItem]) -> LibraryDiff {
        var oldIndex: [String: Int] = [:]
        for (i, it) in old.enumerated() { oldIndex[it.path] = i }
        var d = LibraryDiff()
        var newPaths = Set<String>()
        var common: [(new: Int, old: Int)] = []
        for (j, it) in new.enumerated() {
            newPaths.insert(it.path)
            if let i = oldIndex[it.path] {
                common.append((j, i))
                if old[i] != it { d.changed.append(j) }
            } else { d.inserts.append(j) }
        }
        for (i, it) in old.enumerated() where !newPaths.contains(it.path) { d.deletes.append(i) }
        // Los que forman la subsecuencia creciente más larga (por índice antiguo) conservan su orden relativo: no se mueven.
        let stay = longestIncreasing(common.map(\.old))
        for (k, c) in common.enumerated() where !stay.contains(k) { d.moves.append((from: c.old, to: c.new)) }
        return d
    }

    /// Posiciones (en `seq`) de una subsecuencia estrictamente creciente de longitud máxima.
    static func longestIncreasing(_ seq: [Int]) -> Set<Int> {
        var tails: [Int] = [], prev = [Int](repeating: -1, count: seq.count)
        for (i, v) in seq.enumerated() {
            var lo = 0, hi = tails.count
            while lo < hi { let m = (lo + hi) / 2; if seq[tails[m]] < v { lo = m + 1 } else { hi = m } }
            if lo > 0 { prev[i] = tails[lo - 1] }
            if lo == tails.count { tails.append(i) } else { tails[lo] = i }
        }
        var out = Set<Int>(); var k = tails.last ?? -1
        while k >= 0 { out.insert(k); k = prev[k] }
        return out
    }

    /// Aplica el diff a una lista de rutas como lo hace una vista de colección (para comprobar que es coherente).
    public func apply(to old: [String], newCount: Int, newPaths: [String]) -> [String?] {
        var out = [String?](repeating: nil, count: newCount)
        for i in inserts { out[i] = newPaths[i] }
        let gone = Set(deletes).union(moves.map(\.from))
        for m in moves { out[m.to] = old[m.from] }
        var rest = old.indices.filter { !gone.contains($0) }.map { old[$0] }.makeIterator()
        for j in out.indices where out[j] == nil { out[j] = rest.next() }
        return out
    }
}

/// Medidas de la cuadrícula: portadas 2:3 de al menos 120 pt de ancho, columnas que llenan el ancho disponible.
public enum LibraryGridMetrics {
    public static let minCover: CGFloat = 120, spacing: CGFloat = 28, aspect: CGFloat = 1.5
    public static func columns(width: CGFloat) -> Int { max(1, Int(((width + spacing) / (minCover + spacing)).rounded(.down))) }
    /// Ancho de portada (y de celda) para ese ancho útil.
    public static func coverWidth(width: CGFloat) -> CGFloat {
        let n = CGFloat(columns(width: width))
        return max(minCover, ((width - (n - 1) * spacing) / n).rounded(.down))
    }
    public static func coverHeight(width: CGFloat) -> CGFloat { (coverWidth(width: width) * aspect).rounded() }
    /// Píxeles a decodificar: se redondea hacia arriba a múltiplos de 64 para que cambiar el tamaño de la ventana no cree
    /// una entrada de caché por cada ancho.
    public static func pixelBucket(_ px: Int) -> Int { max(64, (px + 63) / 64 * 64) }
    public static func rows(count: Int, columns: Int) -> Int { columns > 0 ? (count + columns - 1) / columns : 0 }

    /// Coloca los filtros en orden y abre otra fila cuando el siguiente no cabe.
    public static func filterFrames(widths: [CGFloat], width: CGFloat, height: CGFloat, gap: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0
        return widths.map { preferredWidth in
            let itemWidth = min(preferredWidth, width)
            if x > 0, x + itemWidth > width {
                x = 0
                y += height + gap
            }
            let frame = CGRect(x: x, y: y, width: itemWidth, height: height)
            x = frame.maxX + gap
            return frame
        }
    }
}

/// Portada tipográfica: el tono depende solo del título (FNV-1a de 64 bits sobre el título plegado), estable entre ejecuciones.
public enum CoverPlaceholder {
    private static func hash(_ title: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in LibraryText.fold(title.trimmingCharacters(in: .whitespacesAndNewlines)).utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }
    public static func hue(for title: String) -> Double { Double(hash(title) % 360) / 360 }
    /// Posición en una paleta de `count` colores (la misma para el mismo título).
    public static func index(for title: String, count: Int) -> Int { count > 0 ? Int((hash(title) >> 8) % UInt64(count)) : 0 }
}

/// Notas + pines + anotaciones de un documento, leídos de sus JSON (solo al cargar la biblioteca; el resultado va en la caché).
public enum NotesCounter {
    static var defaultRoot: URL { NotesFile.appSupport("") }
    private static func files(_ id: String, _ root: URL) -> [URL] {
        ["annotations", "pins", "notes"].map { root.appendingPathComponent($0).appendingPathComponent("\(id).json") }
    }
    /// Marca barata (tamaño y fecha de los tres JSON): si no cambia, el conteo guardado sigue valiendo.
    public static func stamp(documentID: String, root: URL? = nil) -> Double {
        var s = 0.0
        for u in files(documentID, root ?? defaultRoot) {
            guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
            s += (v.contentModificationDate?.timeIntervalSince1970 ?? 0) + Double(v.fileSize ?? 0)
        }
        return s
    }
    public static func count(documentID: String, root: URL? = nil) -> Int {
        let f = files(documentID, root ?? defaultRoot)
        func json(_ u: URL) -> Any? { (try? Data(contentsOf: u)).flatMap { try? JSONSerialization.jsonObject(with: $0) } }
        var n = 0
        if let a = json(f[0]) as? [Any] { n += a.count }
        if let p = (json(f[1]) as? [String: Any])?["pins"] as? [Any] { n += p.count }
        if let s = (json(f[2]) as? [String: Any])?["summary"] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { n += 1 }
        return n
    }
}

/// Sesión guardada de cada documento, leída una vez mientras el archivo no cambie (la biblioteca la consulta al cargar,
/// no en cada refresco). `clear()` al soltar la biblioteca.
public enum SessionProgressCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var memo: [String: (stamp: Double, state: SessionState?)] = [:]
    public static func lookup(documentID: String, directory: URL = SessionStore.defaultDirectory) -> SessionState? {
        let url = directory.appendingPathComponent("\(documentID).json")
        guard let v = try? url.resourceValues(forKeys: [.contentModificationDateKey]) else { return nil }
        let stamp = v.contentModificationDate?.timeIntervalSince1970 ?? 0
        lock.lock()
        if let m = memo[directory.path + documentID], m.stamp == stamp { lock.unlock(); return m.state }
        lock.unlock()
        let st = SessionStore(directory: directory, documentID: documentID).load()
        lock.lock(); memo[directory.path + documentID] = (stamp, st); lock.unlock()
        return st
    }
    public static func clear() { lock.lock(); memo = [:]; lock.unlock() }
}
