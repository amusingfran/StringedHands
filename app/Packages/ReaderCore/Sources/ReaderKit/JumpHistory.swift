import Foundation

/// Posición en el documento: página (0-based) y punto en coordenadas de página.
public struct Location: Equatable, Codable, Sendable {
    public var page: Int
    public var x: Double
    public var y: Double
    public init(page: Int, x: Double = 0, y: Double = 0) { self.page = page; self.x = x; self.y = y }
}

/// Historial de saltos estilo navegador: atrás / adelante.
public struct JumpHistory {
    public private(set) var back: [Location] = []
    public private(set) var forward: [Location] = []
    public let limit: Int

    public init(limit: Int = 200) { self.limit = limit }

    public var canGoBack: Bool { !back.isEmpty }
    public var canGoForward: Bool { !forward.isEmpty }

    /// Registra la posición previa a un salto. Un salto nuevo descarta el "adelante".
    public mutating func recordJump(from origin: Location) {
        if back.last != origin {
            back.append(origin)
            if back.count > limit { back.removeFirst(back.count - limit) }
        }
        forward.removeAll()
    }

    public mutating func goBack(from current: Location) -> Location? {
        guard let target = back.popLast() else { return nil }
        forward.append(current)
        return target
    }

    public mutating func goForward(from current: Location) -> Location? {
        guard let target = forward.popLast() else { return nil }
        back.append(current)
        return target
    }
}

/// Detecta "scrolls grandes": cuando la posición estable (tras una pausa) queda a más de
/// `threshold` páginas de la posición estable anterior, devuelve el origen para registrarlo.
public struct ScrollJumpDetector {
    public let threshold: Int
    public private(set) var anchor: Location?

    public init(threshold: Int = 3) { self.threshold = threshold }

    public mutating func reset(to loc: Location?) { anchor = loc }

    public mutating func settled(at loc: Location) -> Location? {
        defer { anchor = loc }
        guard let a = anchor, abs(loc.page - a.page) > threshold else { return nil }
        return a
    }
}
