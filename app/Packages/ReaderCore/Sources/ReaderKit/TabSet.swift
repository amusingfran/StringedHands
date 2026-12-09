import Foundation

/// Lado de la vista dividida.
public enum TabSide: Int, Sendable {
    case left = 0, right = 1
    public var other: TabSide { self == .left ? .right : .left }
}

/// Pestañas de una ventana y cuáles se ven. Lógica pura (sin UI): las pestañas tienen un identificador estable,
/// `order` es el orden de la barra y `shown` lo que muestran los paneles (1 o 2, de izquierda a derecha).
/// Dividir no cierra nada: el lado que se quita vuelve a ser una pestaña más.
public struct TabSet: Equatable, Sendable {
    public private(set) var order: [Int] = []
    public private(set) var shown: [Int] = []
    /// Panel con el foco (índice en `shown`).
    public private(set) var active = 0
    /// Pestaña fija (la biblioteca): siempre la primera, no se cierra, no se mueve y no cuenta para ⌘1…⌘9.
    public private(set) var pinned: Int?
    private var nextID = 1

    public init() {}

    public var isSplit: Bool { shown.count == 2 }
    public var isEmpty: Bool { order.isEmpty }
    public var count: Int { order.count }
    public var activeTab: Int? { shown.indices.contains(active) ? shown[active] : nil }
    public func slot(of id: Int) -> Int? { shown.firstIndex(of: id) }
    public func contains(_ id: Int) -> Bool { order.contains(id) }

    /// Crea la pestaña fija al principio de la barra (una sola). Si no había ninguna, queda a la vista.
    @discardableResult
    public mutating func addPinned() -> Int {
        if let p = pinned { return p }
        let id = nextID; nextID += 1
        order.insert(id, at: 0); pinned = id
        if shown.isEmpty { shown = [id]; active = 0 }
        return id
    }
    /// Pestañas de documento (todas menos la fija), en orden de barra.
    public var documents: [Int] { order.filter { $0 != pinned } }

    /// Crea una pestaña justo después de `after` (por defecto, la activa) sin mostrarla. Si no había ninguna, queda a la vista.
    @discardableResult
    public mutating func add(after: Int? = nil) -> Int {
        let id = nextID; nextID += 1
        if let anchor = after ?? activeTab, let i = order.firstIndex(of: anchor) { order.insert(id, at: i + 1) } else { order.append(id) }
        if shown.isEmpty { shown = [id]; active = 0 }
        return id
    }

    /// Pestaña nueva que pasa a verse en el panel activo (la que se veía allí queda como pestaña de fondo).
    @discardableResult
    public mutating func open() -> Int {
        let id = add()
        show(id)
        return id
    }

    /// Selecciona una pestaña: si ya se ve, su panel recibe el foco; si no, ocupa el panel activo.
    public mutating func show(_ id: Int) {
        guard order.contains(id) else { return }
        if id == pinned || shown.isEmpty {
            shown = [id]; active = 0
        } else if let s = shown.firstIndex(of: id) {
            active = s
        } else {
            shown[active] = id
        }
    }

    /// ¿Soltar esta pestaña en ese lado cambiaría algo? (para pintar o no el indicador)
    public func canDrop(_ id: Int, on side: TabSide) -> Bool {
        guard id != pinned, order.contains(id), let cur = shown.first, cur != pinned else { return false }
        return isSplit ? shown[side.rawValue] != id : cur != id
    }

    /// Arrastrar una pestaña a un lado: se ve allí y el otro lado muestra lo que se veía antes.
    /// Con dos paneles, si ya se veía en el otro lado se intercambian; si no, desplaza a la que estaba en ese lado (que sigue abierta).
    @discardableResult
    public mutating func drop(_ id: Int, on side: TabSide) -> Bool {
        guard canDrop(id, on: side) else { return false }
        let s = side.rawValue
        if isSplit {
            if shown[1 - s] == id { shown.swapAt(0, 1) } else { shown[s] = id }
        } else {
            shown = side == .left ? [id, shown[0]] : [shown[0], id]
        }
        active = s
        return true
    }

    /// Cierra una pestaña. Con la división abierta, el otro lado se queda solo; con un solo panel se ve la vecina.
    public mutating func close(_ id: Int) {
        guard id != pinned, let i = order.firstIndex(of: id) else { return }
        order.remove(at: i)
        guard let s = shown.firstIndex(of: id) else {
            if let cur = activeTab { active = shown.firstIndex(of: cur) ?? 0 }
            return
        }
        if isSplit { shown = [shown[1 - s]] }
        else { shown = order.isEmpty ? [] : [order[min(i, order.count - 1)]] }
        active = 0
    }

    /// Cierra todas menos una, que pasa a verse sola.
    public mutating func closeOthers(keeping id: Int) {
        guard order.contains(id) else { return }
        order = (pinned.map { [$0] } ?? []) + (id == pinned ? [] : [id]); shown = [id]; active = 0
    }

    /// Cierra el panel `slot`: su pestaña sigue en la barra y el otro panel se queda solo. false si no hay división.
    @discardableResult
    public mutating func closeSide(_ slot: Int) -> Bool {
        guard isSplit, (0..<2).contains(slot) else { return false }
        shown = [shown[1 - slot]]; active = 0
        return true
    }

    /// Quita la división conservando el panel activo.
    @discardableResult
    public mutating func unsplit() -> Bool { closeSide(1 - active) }

    /// Da el foco a un panel. false si no existe o ya lo tenía.
    @discardableResult
    public mutating func activateSlot(_ slot: Int) -> Bool {
        guard shown.indices.contains(slot), slot != active else { return false }
        active = slot; return true
    }

    /// Alterna el foco entre paneles; con uno solo no hace nada.
    public mutating func focusNextSlot() { if isSplit { active = 1 - active } }

    /// Pestaña siguiente (+1) o anterior (−1) a la activa, en círculo.
    public mutating func select(offset: Int) {
        guard let cur = activeTab, let i = order.firstIndex(of: cur), order.count > 1 else { return }
        show(order[((i + offset) % order.count + order.count) % order.count])
    }

    /// ⌘1…⌘9: el documento número `n` (1 = primero, sin contar la pestaña fija); ⌘9 va al último, como en los navegadores. false si no existe.
    @discardableResult
    public mutating func select(number n: Int) -> Bool {
        let docs = documents
        guard n >= 1, !docs.isEmpty else { return false }
        if n == 9 { show(docs[docs.count - 1]); return true }
        guard n <= docs.count else { return false }
        show(docs[n - 1]); return true
    }

    /// Reordena la barra: la pestaña pasa al hueco `index` (contado antes de quitarla de su sitio).
    public mutating func move(_ id: Int, toIndex index: Int) {
        guard id != pinned, let from = order.firstIndex(of: id) else { return }
        order.remove(at: from)
        let to = max(pinned == nil ? 0 : 1, min(order.count, index > from ? index - 1 : index))
        order.insert(id, at: to)
    }
}

/// Pila acotada de documentos cerrados (⇧⌘T los reabre del más reciente al más antiguo). Lógica pura: guarda rutas.
public struct ClosedTabStack: Equatable, Sendable {
    public private(set) var paths: [String] = []
    public let limit: Int
    public init(limit: Int = 12) { self.limit = max(1, limit) }
    public var isEmpty: Bool { paths.isEmpty }

    /// Apunta un documento cerrado; si ya estaba en la pila sube al tope (sin duplicados).
    public mutating func push(_ path: String) {
        paths.removeAll { $0 == path }
        paths.append(path)
        if paths.count > limit { paths.removeFirst(paths.count - limit) }
    }
    /// El cerrado más recientemente que cumple `isValid` (p. ej. que el archivo siga existiendo); los que no valen se descartan.
    public mutating func pop(where isValid: (String) -> Bool = { _ in true }) -> String? {
        while let p = paths.popLast() { if isValid(p) { return p } }
        return nil
    }
}
