import SwiftUI

/// The macOS 27 SDK declares `@State` as a macro whose implementation plugin
/// (SwiftUIMacros) ships only with the full Xcode app. `State` is still a
/// property wrapper underneath; a typealias resolves to the type, not the
/// macro, so this builds with just the Command Line Tools and behaves
/// identically.
public typealias ViewState<Value> = State<Value>
