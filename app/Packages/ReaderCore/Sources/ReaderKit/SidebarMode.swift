import Foundation

public enum SidebarMode: String, Codable, Sendable { case thumbnails, outline, annotations }

/// Pestaña activa de la barra lateral, recordada entre ejecuciones.
public struct SidebarPreferences {
    private let defaults: UserDefaults
    private static let key = "sidebarMode"
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var stored: SidebarMode? {
        get { defaults.string(forKey: Self.key).flatMap(SidebarMode.init(rawValue:)) }
        nonmutating set { defaults.set(newValue?.rawValue, forKey: Self.key) }
    }

    /// Pestañas que se ofrecen: sin índice en el PDF, la de índice no existe (solo miniaturas y anotaciones).
    public static func availableModes(hasOutline: Bool) -> [SidebarMode] {
        hasOutline ? [.thumbnails, .outline, .annotations] : [.thumbnails, .annotations]
    }

    /// Modo inicial: el guardado, salvo que pida índice y el PDF no tenga; sin preferencia, índice si existe.
    public static func initialMode(stored: SidebarMode?, hasOutline: Bool) -> SidebarMode {
        switch stored {
        case .outline?: return hasOutline ? .outline : .thumbnails
        case .thumbnails?, .annotations?: return .thumbnails
        case nil: return hasOutline ? .outline : .thumbnails
        }
    }
}
