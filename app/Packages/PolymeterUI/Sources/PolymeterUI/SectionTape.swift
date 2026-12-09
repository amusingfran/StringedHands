import MetronomeKit
import SwiftUI

/// The sections of the program, in order. Click one to select it; click the
/// selected one again for its settings.
struct SectionTape: View {
    @Environment(MetronomeStore.self) private var store
    @Environment(\.finish) private var finish
    @ViewState private var settingsFor: UUID?

    var body: some View {
        HStack(spacing: 6) {
            Scroller(axis: .horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(store.project.sections.enumerated()), id: \.element.id) { i, s in
                        tab(i, s)
                    }
                    IconKey(symbol: "plus", label: "Add a section") { store.addSection() }
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 2)
            }
            .frame(height: 36)
        }
    }

    private func tab(_ i: Int, _ s: SectionModel) -> some View {
        let selected = s.id == store.selectedSectionID
        let hearing = store.isPlaying && store.hearingSectionIndex == i
        return Button {
            if selected { settingsFor = s.id } else { store.selectedSectionID = s.id }
        } label: {
            HStack(spacing: 6) {
                Text(sectionLetter(i)).font(Face.silk(10)).opacity(0.6)
                Text(s.name).font(Face.name(12)).lineLimit(1)
                switch s.tempo {
                case .constant(let b): Text("\(b)").font(Face.silk(10)).opacity(0.6)
                case .ramp(let f, let t): Text("\(f)→\(t)").font(Face.silk(10)).opacity(0.6)
                }
                if selected {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 9, weight: .bold)).opacity(0.6)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .overlay(alignment: .bottom) {
                if hearing { Capsule().fill(finish.signal).frame(height: 2).padding(.horizontal, 8).offset(y: 3) }
            }
        }
        .buttonStyle(FlatKey(radius: 8, latched: selected))
        .help(selected ? "Section settings" : "Select the section")
        .accessibilityLabel("Section \(sectionLetter(i)), \(s.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .popover(isPresented: Binding(get: { settingsFor == s.id }, set: { if !$0 { settingsFor = nil } }), arrowEdge: .bottom) {
            SectionSettings(sectionID: s.id)
        }
    }
}

/// Name, repeats, tempo ramp and order of one section. Shown in a system
/// popover, so it uses system controls.
private struct SectionSettings: View {
    @Environment(MetronomeStore.self) private var store
    let sectionID: UUID

    var body: some View {
        @Bindable var store = store
        if let i = store.project.sections.firstIndex(where: { $0.id == sectionID }) {
            let isRamp: Bool = { if case .ramp = store.project.sections[i].tempo { true } else { false } }()
            Form {
                TextField("Name", text: $store.project.sections[i].name)
                Stepper("Repeticiones: \(store.project.sections[i].repeats)", value: $store.project.sections[i].repeats, in: 1...99)
                Toggle("Tempo ramp", isOn: Binding(
                    get: { isRamp },
                    set: { on in
                        let from = store.project.sections[i].tempo.startBPM
                        store.project.sections[i].tempo = on ? .ramp(from: from, to: clampBPM(from + 20)) : .constant(bpm: from)
                    }
                ))
                if case .ramp(let from, let to) = store.project.sections[i].tempo {
                    Stepper("Final tempo: \(to) bpm", value: Binding(
                        get: { to }, set: { store.project.sections[i].tempo = .ramp(from: from, to: clampBPM($0)) }
                    ), in: bpmRange)
                    Text("The tempo moves from \(from) to \(to) bpm over the section.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Repeat the program at the end", isOn: $store.project.looping)
                HStack {
                    Button("Move earlier") { store.moveSection(sectionID, by: -1) }.disabled(i == 0)
                    Button("Move later") { store.moveSection(sectionID, by: 1) }
                        .disabled(i == store.project.sections.count - 1)
                }
                HStack {
                    Button("Duplicate") { store.duplicateSection(sectionID) }
                    Button("Delete", role: .destructive) { store.removeSection(sectionID) }
                        .disabled(store.project.sections.count <= 1)
                }
            }
            .formStyle(.grouped)
            .frame(width: 320)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
