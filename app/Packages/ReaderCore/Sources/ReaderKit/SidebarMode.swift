import Foundation

public enum SidebarMode: String, Codable, Sendable { case thumbnails, outline, annotations }

/// Active sidebar tab, remembered between runs.
public struct SidebarPreferences {
    private let defaults: UserDefaults
    private static let key = "sidebarMode"
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var stored: SidebarMode? {
        get { defaults.string(forKey: Self.key).flatMap(SidebarMode.init(rawValue:)) }
        nonmutating set { defaults.set(newValue?.rawValue, forKey: Self.key) }
    }

    /// Tabs offered: with no outline in the PDF, the outline tab doesn't exist (only thumbnails and annotations).
    public static func availableModes(hasOutline: Bool) -> [SidebarMode] {
        hasOutline ? [.thumbnails, .outline, .annotations] : [.thumbnails, .annotations]
    }

    /// Initial mode: the saved one, unless it asks for the outline and the PDF has none; with no preference, outline if present.
    public static func initialMode(stored: SidebarMode?, hasOutline: Bool) -> SidebarMode {
        switch stored {
        case .outline?: return hasOutline ? .outline : .thumbnails
        case .thumbnails?, .annotations?: return .thumbnails
        case nil: return hasOutline ? .outline : .thumbnails
        }
    }
}
