import MetronomeKit
import SwiftUI

/// Tempo slider under the display: the one control for tempo, with a step
/// key at each end for single BPM changes.
struct TempoBar: View {
    @Environment(MetronomeStore.self) private var store
    @Environment(\.finish) private var finish

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 10) {
            step("minus", "Tempo down 1 bpm", -1)
            VStack(spacing: 1) {
                FlatSlider(label: "Tempo", value: $store.bpm, range: bpmRange, tint: finish.signal, thumb: 18)
                HStack {
                    ForEach([1, 100, 200, 300, 400, 500], id: \.self) { v in
                        Text("\(v)").font(Face.silk(8.5)).foregroundStyle(finish.inkDim)
                        if v != 500 { Spacer(minLength: 0) }
                    }
                }
                .padding(.horizontal, 4)
                .accessibilityHidden(true)
            }
            step("plus", "Tempo up 1 bpm", 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .panel()
    }

    private func step(_ symbol: String, _ label: String, _ delta: Int) -> some View {
        RepeatButton(action: { store.nudgeBPM(delta) }) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(finish.keyInk)
                .frame(width: 34, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(finish.key).liftShadow())
                .contentShape(Rectangle())
        }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { store.nudgeBPM(delta) }
    }
}

/// Transport, bar, volume and the disappearing click.
struct TempoPanel: View {
    @Environment(MetronomeStore.self) private var store
    @Environment(\.finish) private var finish

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 12) {
            Button {
                store.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: store.isPlaying ? "stop.fill" : "play.fill").font(.system(size: 15, weight: .bold))
                    Text(store.isPlaying ? "STOP" : "START").font(Face.silk(12)).tracking(2)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
            }
            .buttonStyle(FlatKey(radius: 12, prominent: true))
            .disabled(!store.hasEngine)
            .help("Start or stop (space bar)")
            .accessibilityLabel(store.isPlaying ? "Stop" : "Start")

            HStack(spacing: 10) {
                Button {
                    store.tap()
                } label: {
                    Text("TAP").font(Face.silk(11)).tracking(2).frame(maxWidth: .infinity).frame(height: 34)
                }
                .buttonStyle(FlatKey())
                .help("Tap the tempo (T key)")
                .accessibilityLabel("Tap tempo")

                VStack(alignment: .leading, spacing: 3) {
                    Silk("Bar")
                    ArrowStepper(
                        label: "Beats per bar",
                        value: Binding(
                            get: { store.selectedSection?.bar ?? 4 },
                            set: { v in if let i = store.selectedSectionIndex { store.project.sections[i].bar = v } }
                        ),
                        range: SectionModel.barRange, width: 70
                    )
                }
            }

            row("Volume") {
                Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(finish.inkDim)
                LevelSlider(label: "Master volume", value: $store.masterGain, resetTo: 0.8)
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 10)).foregroundStyle(finish.inkDim)
            }

            Rectangle().fill(finish.line).frame(height: 1)

            // Disappearing click.
            HStack {
                Silk("Gap click", dim: false)
                Spacer()
                FlatSwitch(label: "Gap click", isOn: $store.project.gap.enabled)
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Silk("Plays")
                    ArrowStepper(label: "Bars with click", value: $store.project.gap.play, range: GapModel.range, width: 70)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Silk("Rests")
                    ArrowStepper(label: "Silent bars", value: $store.project.gap.mute, range: GapModel.range, width: 70)
                }
                Text("bars").font(Face.silk(9)).foregroundStyle(finish.inkDim).padding(.top, 14)
            }
            .opacity(store.project.gap.enabled ? 1 : 0.45)
            HStack {
                Silk("Grid during silence")
                Spacer()
                FlatSwitch(label: "Show the grid during silent bars", isOn: $store.project.gap.showVisual)
            }
            .opacity(store.project.gap.enabled ? 1 : 0.45)

            Spacer(minLength: 0)
        }
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Silk(title)
            HStack(spacing: 6) { content() }
        }
    }
}
