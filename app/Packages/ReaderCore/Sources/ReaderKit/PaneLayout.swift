import Foundation

/// Disposición de paneles de una ventana: uno o dos, con uno activo. Lógica pura (sin UI).
public struct PaneLayout: Equatable {
    public private(set) var count: Int = 1
    public private(set) var active: Int = 0

    public init() {}

    public var isSplit: Bool { count == 2 }

    /// 1 -> 2. El panel nuevo (índice 1) queda activo. false si ya hay dos.
    @discardableResult
    public mutating func split() -> Bool {
        guard count == 1 else { return false }
        count = 2; active = 1
        return true
    }

    /// Cierra el panel `index`. El que queda pasa a ser el 0 y queda activo. false con un solo panel o índice inválido.
    @discardableResult
    public mutating func close(_ index: Int) -> Bool {
        guard count == 2, (0..<count).contains(index) else { return false }
        count = 1; active = 0
        return true
    }

    /// Activa un panel. false si el índice no existe o ya era el activo.
    @discardableResult
    public mutating func activate(_ index: Int) -> Bool {
        guard (0..<count).contains(index), index != active else { return false }
        active = index
        return true
    }

    /// Alterna entre paneles y devuelve el activo; con un panel devuelve 0.
    public mutating func focusNext() -> Int {
        if count > 1 { active = (active + 1) % count }
        return active
    }
}
