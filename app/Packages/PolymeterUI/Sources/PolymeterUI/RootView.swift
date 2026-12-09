import AppKit
import MetronomeKit
import StringHubDesign
import SwiftUI

/// Polymeter as a String Hub module: the instrument face (display, tempo panel, layer bank and
/// section tape) drawn with String Hub's tokens. The window chrome, guide, icon and settings of the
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
    /// String Hub v3 finish: harmonious studio surfaces, dark sunken oscilloscope glass,
    /// Cobalt/Cyan signal accent and vibrant multi-layer rhythm lamps.
    static func hub(dark: Bool) -> Finish {
        func c(_ t: Token) -> Color { let v = t.resolved(dark: dark); return Color(.sRGB, red: v.r, green: v.g, blue: v.b, opacity: v.a) }
        return Finish(
            body: c(Tokens.surfaceCanvas), bodyLit: c(Tokens.surfaceFloating), bodyShade: c(Tokens.surfaceSubtle),
            well: dark ? Color(hex: 0x0B0D11) : Color(hex: 0xD8DCE6),
            key: c(Tokens.surfaceFloating), keyLit: c(Tokens.surfaceFloating), keyShade: c(Tokens.surfaceSubtle),
            ink: c(Tokens.inkPrimary), inkDim: c(Tokens.inkMuted), keyInk: c(Tokens.inkPrimary),
            signal: c(Tokens.ctaFill), onSignal: c(Tokens.ctaInk),
            screen: Color(hex: dark ? 0x0B0D12 : 0x131620), screenInk: Color(hex: 0xEFF2F8), screenDim: Color(hex: 0x969FB0),
            shadow: dark ? 0.5 : 0.25, gleam: dark ? 0.22 : 0.82, isDark: dark
        )
    }
}
