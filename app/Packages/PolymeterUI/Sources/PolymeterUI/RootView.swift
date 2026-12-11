import AppKit
import MetronomeKit
import StringHubDesign
import SwiftUI

/// Polymeter as a Stringed Hands module: the instrument face (display, tempo panel, layer bank and
/// section tape) drawn with Stringed Hands's tokens. The window chrome, guide, icon and settings of the
/// standalone app stay in Polymeter.
public struct PolymeterModule: View {
    @Environment(MetronomeStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    public init() {}

    public var body: some View {
        InstrumentFace()
            .environment(\.finish, .hub(dark: scheme == .dark))
            .task(id: store.isPlaying) {
                // Keep the UI's transport state in step with the audio thread while it plays
                // (a program that does not loop stops on its own). Nothing runs when stopped.
                while store.isPlaying, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(60))
                    if let snap = store.snapshot() { store.sync(with: snap) }
                }
            }
    }
}

/// Layout only.
struct InstrumentFace: View {
    @Environment(MetronomeStore.self) private var store
    @Environment(\.finish) private var finish

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                SectionTape()
                Spacer(minLength: 0)
            }
            .frame(height: 44)

            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 10) {
                    DisplayView().frame(minHeight: 250)
                    TempoBar()
                }
                TempoPanel()
                    .frame(width: 228)
                    .padding(14)
                    .panel(radius: 12)
            }
            .frame(minHeight: 330)

            LayerBank()
                .frame(height: LayerBank.height(layers: store.selectedSection?.layers.count ?? 1))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(finish.body)
    }
}

extension Finish {
    /// Stringed Hands v3 finish: harmonious studio surfaces, dark sunken oscilloscope glass,
    /// Cobalt/Cyan signal accent and vibrant multi-layer rhythm lamps.
    static func hub(dark: Bool) -> Finish {
        func c(_ t: Token) -> Color { let v = t.resolved(dark: dark); return Color(.sRGB, red: v.r, green: v.g, blue: v.b, opacity: v.a) }
        let theme = ThemePreferences.shared.choice.theme(dark: dark)
        let material: Finish
        switch theme {
        case .studio, .sky, .loftParade, .dialUp: material = .bone
        case .clay: material = .clay
        case .aloe: material = .lemon
        case .midnight, .orbitVelvet: material = .midnight
        case .black, .lagoon, .tokenFever: material = .graphite
        }
        return Finish(
            body: c(Tokens.surfaceCanvas), bodyLit: c(Tokens.surfaceFloating), bodyShade: c(Tokens.surfaceSubtle),
            well: c(Tokens.surfaceSubtle),
            key: c(Tokens.surfaceFloating), keyLit: c(Tokens.surfaceFloating), keyShade: c(Tokens.surfaceSubtle),
            ink: c(Tokens.inkPrimary), inkDim: c(Tokens.inkMuted), keyInk: c(Tokens.inkPrimary),
            signal: c(Tokens.ctaFill), onSignal: c(Tokens.ctaInk),
            screen: material.screen, screenInk: material.screenInk, screenDim: material.screenDim,
            shadow: material.shadow, gleam: material.gleam, isDark: dark
        )
    }
}
