import Foundation

/// Localización de la interfaz (inglés y español; sigue el idioma del sistema).
/// Un único catálogo, `Resources/Localizable.xcstrings`, con claves semánticas ("toolbar.library"); inglés es el idioma base.
public enum Loc {
    /// Nombre visible de la app. Único sitio del código donde aparece: el renombrado empieza aquí
    /// (y en `APP_NAME` de scripts/bundle.sh). Las cadenas lo reciben como argumento (%@).
    public static let appName = "Reader"

    /// Bundle de recursos de ReaderKit. En la app empaquetada está en Contents/Resources; no se usa `Bundle.module` a ciegas
    /// porque aborta si el paquete no está donde espera (p. ej. en el ayudante de OCR, que vive en Contents/Helpers).
    public static let bundle: Bundle = {
        let name = "Reader_ReaderKit.bundle"
        let roots = [Bundle.main.resourceURL, Bundle.main.bundleURL, Bundle.main.executableURL?.deletingLastPathComponent()]
        for r in roots.compactMap({ $0 }) {
            if let b = Bundle(url: r.appendingPathComponent(name)) { return b }
        }
        return Bundle.module     // swift run / swift test: ruta de compilación
    }()

    /// Bundle forzado a un idioma ("en", "es"); útil en pruebas y para comprobar traducciones. Si no existe, el base.
    public static func bundle(lang: String) -> Bundle {
        if let p = bundle.path(forResource: lang, ofType: "lproj"), let b = Bundle(path: p) { return b }
        return bundle
    }

    /// Idiomas con traducción en el catálogo.
    public static let languages = ["en", "es"]

    /// Idioma de la interfaz en esta ejecución (el primero de las preferencias del sistema que el catálogo cubre; si no, "en").
    public static var language: String { bundle.preferredLocalizations.first ?? "en" }

    /// Cadena localizada con argumentos de formato (%@, %lld, %d). Los plurales usan variaciones del catálogo (se resuelven con el número).
    public static func string(_ key: String, _ args: [CVarArg] = [], bundle b: Bundle? = nil) -> String {
        let b = b ?? bundle
        let fmt = b.localizedString(forKey: key, value: key, table: nil)
        if args.isEmpty { return fmt }
        // El idioma del bundle fija las reglas de plural; el locale del formateador solo afecta a los números.
        let loc = b === bundle ? Locale.current : Locale(identifier: b.preferredLocalizations.first ?? "en")
        return String(format: fmt, locale: loc, arguments: args)
    }
}

/// Atajo: `L(clave)`, `L(clave, n)`. `bundle:` solo se usa en pruebas (`Loc.bundle(lang: "es")`).
public func L(_ key: String, _ args: CVarArg..., bundle: Bundle? = nil) -> String { Loc.string(key, args, bundle: bundle) }
