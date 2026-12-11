import AppKit
import AudioCore
import MetronomeKit
import StringHubDesign
import StringHubKit
import SwiftUI

/// Popover width (DESIGN: 320 pt).
let toolWidth: CGFloat = 320

struct PanelButton: View {
    let title: String
    var symbol: String? = nil
    var help: String? = nil
    var selected = false
    var hue: Token = Tokens.hueTools
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { HubIcon(symbol, size: 15, filled: selected).accessibilityLabel(title) } else { Text(title) }
            }
            .font(.hub(TypeScale.small, selected ? .semibold : .medium))
            .foregroundStyle(selected ? hue.color : Tokens.inkPrimary.color)
            .frame(minWidth: 36, minHeight: 28)
            .padding(.horizontal, 6)
            .background(selected ? hue.wash().color : Tokens.surfaceSubtle.color.opacity(0.45), in: .rect(cornerRadius: Radius.xs))
            .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(selected ? hue.color : Tokens.borderStrong.color, lineWidth: selected ? 1.5 : 1))
            .contentShape(.rect(cornerRadius: Radius.xs))
        }
        .buttonStyle(.plain)
        .help(help ?? title)
    }
}

// MARK: Metronome

/// Time signatures offered in the popover. x/8 count eighths (the BPM is the eighth-note pulse).
enum Meter: String, CaseIterable, Identifiable {
    case m44 = "4/4", m34 = "3/4", m68 = "6/8", m54 = "5/4", m78 = "7/8"
    var id: String { rawValue }
    var pulses: Int { switch self { case .m44: 4; case .m34: 3; case .m68: 6; case .m54: 5; case .m78: 7 } }
    var pattern: [AccentLevel] {
        switch self {
        case .m68: [.strong, .normal, .normal, .strong, .normal, .normal]
        case .m78: [.strong, .normal, .strong, .normal, .strong, .normal, .normal]
        default: [.strong] + Array(repeating: .normal, count: pulses - 1)
        }
    }
}

struct MetronomePanel: View {
    @Environment(SessionStore.self) private var s
    @AppStorage("metronomeMeter") private var meterRaw = Meter.m44.rawValue

    private var m: MetronomeStore { s.metronome }
    private var layer: LayerModel? { m.selectedSection?.layers.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(m.bpm)")
                    .font(.hub(TypeScale.display, .semibold))
                    .accessibilityLabel("\(m.bpm) beats per minute")
                Text("bpm").font(.hub(TypeScale.body)).foregroundStyle(Tokens.inkMuted.color)
                Spacer()
                Button { s.toggleMetronome() } label: {
                    HubIcon(m.isPlaying ? "stop.fill" : "play.fill", size: 15).frame(width: 28)
                }
                .keyboardShortcut(.space, modifiers: [.option])
                .controlSize(.large)
                .help(m.isPlaying ? "Stop  ⌥Space" : "Start  ⌥Space")
                .accessibilityLabel(m.isPlaying ? "Stop metronome" : "Start metronome")
            }
            HStack(spacing: 6) {
                PanelButton(title: "−5") { m.nudgeBPM(-5) }
                PanelButton(title: "−1") { m.nudgeBPM(-1) }
                PanelButton(title: "+1") { m.nudgeBPM(1) }
                PanelButton(title: "+5") { m.nudgeBPM(5) }
                Spacer()
                PanelButton(title: "Tap tempo", symbol: "hand.tap", help: "Tap tempo  T") { m.tap() }
                    .keyboardShortcut("t", modifiers: [])
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(Meter.allCases) { mt in
                        PanelButton(title: mt.rawValue, selected: meterRaw == mt.rawValue) { setMeter(mt) }
                    }
                }
                if let mt = Meter(rawValue: meterRaw), mt == .m68 || mt == .m78 {
                    Label("♪ = beat", systemImage: "info.circle").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                        .help("In \(mt.rawValue) the tempo counts eighth notes.")
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                if let l = layer {
                    AccentBlocks(store: m, pattern: (0..<l.cells).map { l.level($0) }) { i in cycle(i) }
                        .frame(height: 36)
                        .accessibilityElement()
                        .accessibilityLabel("Accents: " + (0..<l.cells).map { name(l.level($0)) }.joined(separator: ", "))
                }
            }
            if let msg = m.message { Text(msg).font(.hub(TypeScale.small)).foregroundStyle(Tokens.statusDanger.color) }
        }
        .padding(16)
        .frame(width: toolWidth)
        .onAppear { syncMeterFromProject() }
    }

    private func name(_ a: AccentLevel) -> String {
        switch a { case .strong: "accent"; case .normal: "normal"; case .silent: "silent" }
    }

    private func setMeter(_ mt: Meter) {
        meterRaw = mt.rawValue
        guard let i = m.selectedSectionIndex else { return }
        var sec = m.project.sections[i]
        sec.bar = mt.pulses
        if sec.layers.isEmpty { sec.layers = [LayerModel(name: "Pulse", pulses: mt.pulses)] }
        sec.layers = [sec.layers[0]]
        sec.layers[0].pulses = mt.pulses
        sec.layers[0].subdiv = 1
        sec.layers[0].fitsBar = true
        sec.layers[0].pattern = mt.pattern
        m.project.sections[i] = sec
    }

    private func cycle(_ cell: Int) {
        guard let i = m.selectedSectionIndex, !m.project.sections[i].layers.isEmpty else { return }
        var l = m.project.sections[i].layers[0]
        var p = (0..<l.cells).map { l.level($0) }
        p[cell] = p[cell].next
        l.pattern = p
        m.project.sections[i].layers[0] = l
    }

    /// A project saved by an older session may carry a meter we do not list; show the closest.
    private func syncMeterFromProject() {
        guard let sec = m.selectedSection else { return }
        if let mt = Meter.allCases.first(where: { $0.pulses == sec.bar && meterRaw == $0.rawValue }) { meterRaw = mt.rawValue; return }
        meterRaw = Meter.allCases.first { $0.pulses == sec.bar }?.rawValue ?? meterRaw
    }
}

// MARK: Tuner

// TunerPanel lives in TunerPanel.swift.

// MARK: Recorder

// RecorderPanel lives in Recorder.swift.
