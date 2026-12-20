import Foundation

/// Interface localisation (English and Spanish; follows the system language).
/// A single catalogue, `Resources/Localizable.xcstrings`, with semantic keys ("toolbar.library"); English is the base language.
public enum Loc {
    /// Visible app name. The only place in the code where it appears: renaming starts here
    /// (and in `APP_NAME` in scripts/bundle.sh). Strings receive it as an argument (%@).
    public static let appName = "Reader"

    /// ReaderKit resource bundle. In the packaged app it is in Contents/Resources; `Bundle.module` isn't used blindly
    /// because it aborts if the bundle isn't where it expects (e.g. in the OCR helper, which lives in Contents/Helpers).
    public static let bundle: Bundle = {
        let name = "ReaderCore_ReaderKit.bundle"
        let roots = [Bundle.main.resourceURL, Bundle.main.bundleURL, Bundle.main.executableURL?.deletingLastPathComponent()]
        for r in roots.compactMap({ $0 }) {
            if let b = Bundle(url: r.appendingPathComponent(name)) { return b }
        }
        return Bundle.module     // swift run / swift test: build path
    }()

    /// Bundle forced to a language ("en", "es"); useful in tests and to check translations. If missing, the base one.
    public static func bundle(lang: String) -> Bundle {
        if let p = bundle.path(forResource: lang, ofType: "lproj"), let b = Bundle(path: p) { return b }
        return bundle
    }

    /// Languages translated in the catalogue.
    public static let languages = ["en", "es"]

    /// Interface language for this run (the first of the system preferences the catalogue covers; otherwise "en").
    public static var language: String { bundle.preferredLocalizations.first ?? "en" }

    /// Localised string with format arguments (%@, %lld, %d). Plurals use catalogue variations (resolved with the number).
    public static func string(_ key: String, _ args: [CVarArg] = [], bundle b: Bundle? = nil) -> String {
        let b = b ?? bundle
        let fmt = b.localizedString(forKey: key, value: key, table: nil)
        if args.isEmpty { return fmt }
        // The bundle's language sets the plural rules; the formatter's locale only affects numbers.
        let loc = b === bundle ? Locale.current : Locale(identifier: b.preferredLocalizations.first ?? "en")
        return String(format: fmt, locale: loc, arguments: args)
    }
}

/// Shortcut: `L(key)`, `L(key, n)`. `bundle:` is only used in tests (`Loc.bundle(lang: "es")`).
public func L(_ key: String, _ args: CVarArg..., bundle: Bundle? = nil) -> String { Loc.string(key, args, bundle: bundle) }
