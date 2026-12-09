import MetronomeKit
import SwiftUI

/// The layers of the selected section. Each row reads left to right in the
/// order the sound is built: pulses → subdivision → pattern.
struct LayerBank: View {
    @Environment(MetronomeStore.self) private var store
    @Environment(\.finish) private var finish

    static let rowHeight: CGFloat = 44
    static let detailHeight: CGFloat = 46
    static let headerHeight: CGFloat = 24

    static func height(layers: Int) -> CGFloat {
        headerHeight + rowHeight * CGFloat(min(max(layers, 1), 6)) + detailHeight + 16
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Scroller {
                VStack(spacing: 0) {
                    if let si = store.selectedSectionIndex {
                        ForEach(Array(store.project.sections[si].layers.enumerated()), id: \.element.id) { li, layer in
                            LayerRow(sectionIndex: si, layerIndex: li, layer: layer)
                            if layer.id == store.selectedLayerID {
                                LayerDetail(sectionIndex: si, layerIndex: li, layer: layer)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .panel()
    }

    private var header: some View {
        HStack(spacing: 10) {
            Silk("Layer").frame(width: 132, alignment: .leading)
            Silk("Pulses").frame(width: 84, alignment: .leading)
            Silk("Subdivision").frame(width: 84, alignment: .leading)
            Silk("Cycle").frame(width: 150, alignment: .leading)
            Silk("Pattern · click: normal → accent → silent")
            Spacer(minLength: 0)
            Button {
                store.addLayer()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus").font(.system(size: 9, weight: .heavy))
                    Text("LAYER").font(Face.silk(9.5)).tracking(1)
                }
                .padding(.horizontal, 9)
                .frame(height: 20)
            }
            .buttonStyle(FlatKey(radius: 6))
            .disabled((store.selectedSection?.layers.count ?? 0) >= 16)
            .help("Add a layer")
            .accessibilityLabel("Add layer")
        }
        .frame(height: Self.headerHeight, alignment: .top)
    }
}

private struct LayerRow: View {
    @Environment(MetronomeStore.self) private var store
    @Environment(\.finish) private var finish
    let sectionIndex: Int
    let layerIndex: Int
    let layer: LayerModel

    private var selected: Bool { store.selectedLayerID == layer.id }

    private func edit(_ change: (inout LayerModel) -> Void) {
        guard sectionIndex < store.project.sections.count,
              layerIndex < store.project.sections[sectionIndex].layers.count else { return }
        change(&store.project.sections[sectionIndex].layers[layerIndex])
    }

    var body: some View {
        let bar = store.project.sections[sectionIndex].bar
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle().fill(Lamp.color(layer.colorIndex)).frame(width: 9, height: 9)
                    .opacity(layer.muted ? 0.35 : 1)
                NameField(
                    label: "Layer name",
                    text: Binding(get: { layer.name }, set: { v in edit { $0.name = v } }),
                    size: 12.5, color: finish.ink
                )
            }
            .frame(width: 132, alignment: .leading)

            ArrowStepper(
                label: "Pulses", value: Binding(get: { layer.pulses }, set: { v in edit { $0.reshape(pulses: v) } }),
                range: LayerModel.pulseRange
            )
            .frame(width: 84, alignment: .leading)
            ArrowStepper(
                label: "Subdivision", value: Binding(get: { layer.subdiv }, set: { v in edit { $0.reshape(subdiv: v) } }),
                range: LayerModel.subdivRange
            )
            .frame(width: 84, alignment: .leading)
            Segments(
                label: "Layer cycle",
                options: [(true, "Bar"), (false, "Own")],
                selection: Binding(get: { layer.fitsBar }, set: { v in edit { $0.fitsBar = v } })
            )
            .frame(width: 150, alignment: .leading)
            .help(
                layer.fitsBar
                    ? "Bar: the \(layer.pulses) pulses are spread over the bar of \(bar) (polyrhythm \(layer.pulses) against \(bar))."
                    : "Own: each pulse lasts one beat and the layer repeats every \(layer.pulses) beats (polymeter)."
            )

            PatternGrid(sectionIndex: sectionIndex, layerIndex: layerIndex, layer: layer)
                .frame(height: 32)
                .frame(maxWidth: .infinity)

            Text("\(Int(layer.pulsesPerMinute(atBPM: store.bpm, bar: bar).rounded()))/min")
                .font(Face.silk(9.5))
                .foregroundStyle(finish.inkDim)
                .frame(width: 52, alignment: .trailing)
                .help("Pulses per minute of this layer")

            Button {
                edit { $0.muted.toggle() }
            } label: {
                Text("M").font(Face.silk(10.5)).frame(width: 26, height: 26)
            }
            .buttonStyle(FlatKey(radius: 7, latched: layer.muted))
            .help(layer.muted ? "Unmute the layer" : "Mute the layer")
            .accessibilityLabel("Mute layer")
            .accessibilityAddTraits(layer.muted ? .isSelected : [])

            GhostIcon(symbol: "xmark", label: "Remove the layer", size: 22) { store.removeLayer(layer.id) }
                .disabled(store.project.sections[sectionIndex].layers.count <= 1)
                .opacity(store.project.sections[sectionIndex].layers.count <= 1 ? 0.3 : 1)
        }
        .frame(height: LayerBank.rowHeight)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? finish.ink.opacity(finish.isDark ? 0.07 : 0.06) : .clear)
        )
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { store.selectedLayerID = layer.id })
    }
}

/// Swing, humanize, sounds and level of the selected layer.
private struct LayerDetail: View {
    @Environment(MetronomeStore.self) private var store
    @Environment(\.finish) private var finish
    let sectionIndex: Int
    let layerIndex: Int
    let layer: LayerModel

    private func edit(_ change: (inout LayerModel) -> Void) {
        guard sectionIndex < store.project.sections.count,
              layerIndex < store.project.sections[sectionIndex].layers.count else { return }
        change(&store.project.sections[sectionIndex].layers[layerIndex])
    }

    private static let swingPresets: [(Int, String)] = [(50, "Straight"), (58, "Light"), (67, "Shuffle"), (75, "Hard")]

    var body: some View {
        let tint = Lamp.color(layer.colorIndex)
        HStack(spacing: 14) {
            group("Swing \(layer.swingApplies ? "\(layer.swing) %" : "· even subdivision")") {
                FlatSlider(
                    label: "Swing", value: Binding(get: { layer.swing }, set: { v in edit { $0.swing = v } }),
                    range: LayerModel.swingRange, tint: tint, resetTo: 50, thumb: 13
                )
                .frame(width: 96)
                HStack(spacing: 2) {
                    ForEach(Self.swingPresets, id: \.0) { p in
                        Button {
                            edit { $0.swing = p.0 }
                        } label: {
                            Text(p.1.uppercased()).font(Face.silk(8.5)).padding(.horizontal, 6).frame(height: 20)
                        }
                        .buttonStyle(FlatKey(radius: 5, latched: layer.swing == p.0))
                        .help("Swing at \(p.0) %")
                    }
                }
            }
            .disabled(!layer.swingApplies)
            .opacity(layer.swingApplies ? 1 : 0.45)
            .help("Delays the second subdivision of each pair. 50 % is straight; 67 % is a triplet shuffle.")

            group("Humanize \(layer.humanize) %") {
                FlatSlider(
                    label: "Humanize", value: Binding(get: { layer.humanize }, set: { v in edit { $0.humanize = v } }),
                    range: LayerModel.humanizeRange, tint: tint, resetTo: 0, thumb: 13
                )
                .frame(width: 96)
            }
            .help("Moves each click randomly around its place, at most this share of the distance between clicks. The tempo does not change.")

            group("Sound") {
                FlatMenu(label: "Pulse sound", options: soundNames, selection: Binding(get: { layer.sound }, set: { v in edit { $0.sound = v } }))
                FlatMenu(label: "Subdivision sound", options: soundNames, selection: Binding(get: { layer.subSound }, set: { v in edit { $0.subSound = v } }))
            }

            group("Level") {
                LevelSlider(label: "Layer level", value: Binding(get: { layer.gain }, set: { v in edit { $0.gain = v } }), tint: tint, resetTo: 1)
                    .frame(width: 70)
            }
            group("Pan") {
                LevelSlider(
                    label: "Stereo position", value: Binding(get: { layer.pan }, set: { v in edit { $0.pan = v } }),
                    tint: finish.line, range: -1...1, resetTo: 0
                )
                .frame(width: 60)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 22)
        .padding(.trailing, 6)
        .frame(height: LayerBank.detailHeight)
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Silk(title, size: 8.5)
            HStack(spacing: 6) { content() }.frame(height: 24)
        }
    }
}

/// The drawn pattern: one bar per click, grouped by pulse. Tall = accent,
/// medium = normal, a thin line = silent. Click a cell to change it; drag to
/// paint the same level across several.
struct PatternGrid: View {
    @Environment(MetronomeStore.self) private var store
    @Environment(\.finish) private var finish
    @Environment(\.staticRender) private var staticRender
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("reduceMotionOverride") private var reduceMotionOverride = false
    let sectionIndex: Int
    let layerIndex: Int
    let layer: LayerModel

    @ViewState private var painting: AccentLevel?
    @ViewState private var lastCell: Int?

    private func set(_ cell: Int, _ level: AccentLevel) {
        guard sectionIndex < store.project.sections.count,
              layerIndex < store.project.sections[sectionIndex].layers.count,
              cell < store.project.sections[sectionIndex].layers[layerIndex].pattern.count else { return }
        if store.project.sections[sectionIndex].layers[layerIndex].pattern[cell] != level {
            store.project.sections[sectionIndex].layers[layerIndex].pattern[cell] = level
            Haptic.detent()
        }
    }

    var body: some View {
        GeometryReader { geo in
            let layout = PatternLayout(pulses: layer.pulses, subdiv: layer.subdiv, size: geo.size)
            let color = Lamp.color(layer.colorIndex)
            let dim = layer.muted ? 0.35 : 1.0
            ZStack {
                Canvas { ctx, _ in
                    for i in 0..<layout.cells {
                        let level = layer.level(i)
                        let r = layout.bar(i, level: level)
                        let path = Path(roundedRect: r, cornerRadius: min(r.width / 2, 2))
                        let onPulse = i % max(layer.subdiv, 1) == 0
                        switch level {
                        case .strong: ctx.fill(path, with: .color(color.opacity(dim)))
                        case .normal: ctx.fill(path, with: .color(color.opacity((onPulse ? 0.62 : 0.4) * dim)))
                        case .silent: ctx.fill(path, with: .color(color.opacity(0.35 * dim)))
                        }
                    }
                }
                if !staticRender {
                    LivePads(
                        spec: PadSpec(
                            pulses: layer.pulses, subdiv: layer.subdiv, pattern: layer.pattern, dimmed: layer.muted,
                            reduceMotion: systemReduceMotion || reduceMotionOverride,
                            sectionIndex: sectionIndex, layerIndex: layerIndex,
                            showInSilence: store.project.gap.showVisual
                        ),
                        playing: store.isPlaying
                    )
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard let cell = layout.cell(at: g.location.x), cell != lastCell else { return }
                        lastCell = cell
                        // The first cell decides what is painted.
                        let level = painting ?? layer.level(cell).next
                        painting = level
                        set(cell, level)
                    }
                    .onEnded { _ in
                        painting = nil
                        lastCell = nil
                    }
            )
        }
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(finish.screen))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pattern of \(layer.name)")
        .accessibilityValue(layer.pattern.map { $0 == .strong ? "acento" : ($0 == .normal ? "normal" : "silencio") }.joined(separator: ", "))
    }
}
