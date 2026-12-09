import Foundation

/// Tono de las páginas: normal, sepia (papel cálido) u oscuro (luminosidad invertida).
public enum PageTone: String, Codable, CaseIterable, Sendable { case normal, sepia, dark }

/// Preferencia de tono de página, persistida en UserDefaults. `darkPages` se mantiene como vista de compatibilidad.
public struct PagePreferences {
    private let defaults: UserDefaults
    private static let key = "darkPages"
    private static let toneKey = "pageTone"
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Si no hay "pageTone" guardado, se migra del antiguo booleano "darkPages".
    public var tone: PageTone {
        get {
            if let s = defaults.string(forKey: Self.toneKey), let t = PageTone(rawValue: s) { return t }
            return defaults.bool(forKey: Self.key) ? .dark : .normal
        }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.toneKey) }
    }

    public var darkPages: Bool {
        get { tone == .dark }
        nonmutating set { tone = newValue ? .dark : .normal }
    }
    @discardableResult
    public func toggleDarkPages() -> Bool { darkPages.toggle(); return darkPages }

    /// normal → sepia → oscuro → normal.
    @discardableResult
    public func cycleTone() -> PageTone {
        let all = PageTone.allCases
        let next = all[(all.firstIndex(of: tone)! + 1) % all.count]
        tone = next
        return next
    }
}
