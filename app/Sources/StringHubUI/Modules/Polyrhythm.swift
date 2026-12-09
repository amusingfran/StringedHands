import MetronomeKit
import StringHubDesign
import SwiftUI

/// Polyrhythm presets: `a` evenly spread over a bar of `b` beats (Polymeter's "bar" cycle), on top of
/// the `b` pulse. They replace the layers of the selected section and keep its tempo.
public struct Polyrhythm: Identifiable, Hashable, Sendable {
    public let a: Int
    public let b: Int
    public var id: String { "\(a):\(b)" }
    public init(a: Int, b: Int) { self.a = a; self.b = b }
    var label: String { "\(a) : \(b)" }

    static let presets = [Polyrhythm(a: 3, b: 2), Polyrhythm(a: 4, b: 3), Polyrhythm(a: 3, b: 4),
                          Polyrhythm(a: 5, b: 4), Polyrhythm(a: 5, b: 3), Polyrhythm(a: 7, b: 4)]
}

extension MetronomeStore {
    public func load(_ p: Polyrhythm) {
        guard let si = selectedSectionIndex else { return }
        var over = LayerModel(name: "\(p.a) over \(p.b)", pulses: p.a, fitsBar: true, colorIndex: 0)
        over.sound = 0; over.subSound = 0
        var pulse = LayerModel(name: "Pulse \(p.b)", pulses: p.b, fitsBar: true, colorIndex: 1)
        pulse.sound = 2; pulse.subSound = 2
        project.sections[si].bar = p.b
        project.sections[si].layers = [over, pulse]
        selectedLayerID = over.id
    }
}

/// Home's entry to Polymeter (DESIGN v3 §4.3). The user asked for the entry only: the presets live inside the module.
struct PolyrhythmFeature: View {
    @Environment(SessionStore.self) private var s
    @Environment(LibraryModel.self) private var lib

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                HubBadgeIcon("polyrhythm", hue: Tokens.hueTools, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Polymeter").font(.hub(TypeScale.heading, .semibold))
                        Text("\(s.metronome.bpm) bpm")
                            .font(.ui(12, .semibold))
                            .foregroundStyle(Tokens.hueTools.color)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Tokens.washTools.color, in: Capsule())
                    }
                    Text("Layered pulses and polyrhythms: play one layer, feel the other.")
                        .font(.hub(TypeScale.small))
                        .foregroundStyle(Tokens.inkMuted.color)
                }
                Spacer(minLength: 8)
                Button { lib.show(.metronome) } label: {
                    HStack(spacing: 5) {
                        Text("Open Polymeter")
                        HubIcon("arrow.right", size: 13)
                    }
                    .font(.hub(TypeScale.small, .semibold))
                    .foregroundStyle(Tokens.hueTools.color)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Tokens.washTools.color, in: .rect(cornerRadius: Radius.sm))
                    .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Tokens.hueTools.color.opacity(0.28), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

        }
        .padding(16)
        .hubCard(tint: Tokens.hueTools)
    }
}
