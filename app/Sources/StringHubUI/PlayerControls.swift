import StringHubDesign
import StringHubKit
import SwiftUI

// MARK: - Tracks: show in the score, mute, solo, volume

/// "Tracks" heading with the switch between one track and all of them stacked.
struct TracksHeader: View {
    @Environment(HubStore.self) private var store

    var body: some View {
        let all = store.shownTracks.count > 1
        HStack(spacing: 6) {
            Text("TRACKS")
                .font(.ui(11.5, .semibold))
                .tracking(0.9)
                .foregroundStyle(Tokens.inkMuted.color)
            Spacer(minLength: 4)
            if (store.info?.tracks.count ?? 0) > 1 {
                Button(all ? "Show one" : "Show all") { store.showAllTracks(!all) }
                    .buttonStyle(.plain)
                    .font(.ui(12, .medium))
                    .foregroundStyle(Tokens.hueTabs.color)
                    .help(all ? "Show only the selected track" : "Stack every track in the score")
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }
}

struct TrackRow: View {
    @Environment(HubStore.self) private var store
    let index: Int
    let track: TrackInfo

    var body: some View {
        let selected = store.selectedTrack == index
        let shown = store.shownTracks.contains(index)
        // In a multitrack score the eye wears the staff's colour.
        let hue: Color = {
            guard store.shownTracks.count > 1, let k = store.shownTracks.firstIndex(of: index) else { return Tokens.hueTabs.color }
            return TabDocumentView.trackHues[k % TabDocumentView.trackHues.count].color
        }()
        let silenced = store.isSilenced(index)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Button { store.toggleShown(index) } label: {
                    HubIcon("eye", size: 14, filled: shown)
                        .foregroundStyle(shown ? hue : Tokens.inkMuted.color.opacity(0.6))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(shown ? "Hide from the score" : "Show in the score, stacked with the others")
                .accessibilityLabel(shown ? "Shown in the score" : "Hidden from the score")

                VStack(alignment: .leading, spacing: 1) {
                    Text(track.name)
                        .font(.hub(TypeScale.body, selected ? .semibold : .regular))
                        .strikethrough(store.muted[index])
                        .foregroundStyle(silenced ? Tokens.inkMuted.color : Tokens.inkPrimary.color)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.ui(11.5))
                        .foregroundStyle(Tokens.inkMuted.color)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    MSToggle(letter: "M", on: store.muted[index], kind: .mute) { store.toggleMute(index) }
                    MSToggle(letter: "S", on: store.soloed[index], kind: .solo) { store.toggleSolo(index) }
                }
            }
            if store.volumes.indices.contains(index) {
                VolumeSlider(value: Binding(get: { store.volumes[index] }, set: { store.setVolume($0, track: index) }),
                             tint: Tokens.hueTabs.color, label: "Volume of \(track.name)")
                    .padding(.leading, 27)
                    .opacity(silenced ? 0.45 : 1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(selected ? Tokens.washTabs.color : .clear, in: .rect(cornerRadius: 8))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Tokens.hueTabs.color.opacity(0.25), lineWidth: 1)
            }
        }
        .contentShape(.rect(cornerRadius: 8))
        .onTapGesture { store.selectedTrack = index }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Track \(track.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var subtitle: String {
        if track.drums { return track.instrument }
        let tuning = "\(track.strings) str · \(track.tuning.joined(separator: " "))"
        return track.instrument.isEmpty ? tuning : "\(track.instrument) · \(tuning)"
    }
}

/// A thin volume slider with its percentage; double-click the number to go back to 100 %.
struct VolumeSlider: View {
    @Binding var value: Float
    let tint: Color
    let label: String

    var body: some View {
        HStack(spacing: 6) {
            HubIcon("speaker.wave.2", size: 11)
                .foregroundStyle(Tokens.inkMuted.color)
            Slider(value: $value, in: 0...1)
                .controlSize(.mini)
                .tint(tint)
                .accessibilityLabel(label)
                .accessibilityValue("\(Int((value * 100).rounded())) percent")
            Text("\(Int((value * 100).rounded()))")
                .font(.ui(11, .medium))
                .monospacedDigit()
                .foregroundStyle(Tokens.inkMuted.color)
                .frame(width: 26, alignment: .trailing)
                .onTapGesture(count: 2) { value = 1 }
                .help("Double-click: back to 100")
        }
    }
}

// MARK: - Transport pieces

/// Previous bar · "Bar 12 of 98" · next bar, with the time at that bar.
struct BarStepper: View {
    @Environment(HubStore.self) private var store

    var body: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "chevron.left", label: "Previous bar  ,") { store.stepBar(-1) }
            VStack(alignment: .leading, spacing: 0) {
                Text(store.barLabel)
                    .font(.hub(TypeScale.small, .medium))
                Text(timeLabel)
                    .font(.ui(11))
                    .monospacedDigit()
                    .foregroundStyle(Tokens.inkMuted.color)
            }
            .frame(minWidth: 96, alignment: .leading)
            IconButton(symbol: "chevron.right", label: "Next bar  .") { store.stepBar(1) }
        }
    }

    /// Updated once per bar, like the bar number (no per-frame SwiftUI work).
    private var timeLabel: String {
        let at = store.document?.barStart(bar: store.currentBar) ?? 0
        return "\(HubStore.clock(at)) / \(HubStore.clock(store.duration))"
    }
}

/// The song click: a button to turn it on and off, and its volume next to it.
struct SongClickControl: View {
    @Environment(HubStore.self) private var store
    @State private var showVolume = false

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 0) {
            IconButton(symbol: "metronome", label: store.click ? "Song click: on  K" : "Song click: off  K", active: store.click, hue: Tokens.hueTools) {
                store.click.toggle()
            }
            .accessibilityValue(store.click ? "on" : "off")
            Button { showVolume.toggle() } label: {
                HubIcon("chevron.down", size: 10)
                    .foregroundStyle(Tokens.inkMuted.color)
                    .frame(width: 14, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click volume")
            .accessibilityLabel("Click volume")
            .popover(isPresented: $showVolume, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Song click").font(.hub(TypeScale.body, .semibold))
                    VolumeSlider(value: $store.clickVolume, tint: Tokens.hueTools.color, label: "Click volume")
                        .frame(width: 200)
                    Toggle("Click on", isOn: $store.click)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(14)
            }
        }
    }
}

/// Shown over the score once the user scrolls away while it plays.
struct FollowButton: View {
    @Environment(HubStore.self) private var store

    var body: some View {
        if store.isPlaying && !store.followPlayback {
            Button { store.followPlayback = true } label: {
                HStack(spacing: 6) {
                    HubIcon("scope", size: 13)
                    Text("Follow playback").font(.ui(12.5, .semibold))
                }
                .foregroundStyle(Tokens.ctaInk.color)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Tokens.ctaFill.color, in: .capsule)
                .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
            }
            .buttonStyle(.plain)
            .padding(14)
            .help("Scroll with the cursor again")
            .transition(.opacity)
        }
    }
}

// MARK: - Track cues

/// "Cues": from a bar on, the score switches to another track (rhythm, then the solo).
struct CuesControl: View {
    @Environment(HubStore.self) private var store
    @State private var editing = false

    var body: some View {
        let on = store.cuesOn && !store.cues.isEmpty
        Button { editing.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.swap").font(.system(size: 11, weight: .semibold))
                Text(store.cues.isEmpty ? "Cues" : "Cues · \(store.cues.count)").font(.ui(12, on ? .semibold : .medium))
            }
            .foregroundStyle(on ? Tokens.hueTabs.color : Tokens.inkPrimary.color)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(on ? Tokens.washTabs.color : .clear, in: .rect(cornerRadius: Radius.xs))
            .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(on ? Tokens.hueTabs.color : Tokens.borderStrong.color, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Track cues: switch the score to another track at a bar")
        .popover(isPresented: $editing, arrowEdge: .top) { CueEditor() }
        .accessibilityLabel("Track cues, \(store.cues.count)")
    }
}

struct CueEditor: View {
    @Environment(HubStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let tracks = store.info?.tracks ?? []
        let bars = Int(store.info?.barCount ?? 1)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Track cues").font(.hub(TypeScale.body, .semibold))
                Spacer()
                Toggle("Switch while playing", isOn: $store.cuesOn)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            Text("From each cue's bar on, the score shows that track. Use it to follow your part: the rhythm, then the solo.")
                .font(.ui(12))
                .foregroundStyle(Tokens.inkMuted.color)
                .fixedSize(horizontal: false, vertical: true)

            if store.cues.isEmpty {
                Text("No cues yet.")
                    .font(.ui(12.5))
                    .foregroundStyle(Tokens.inkMuted.color)
            } else {
                VStack(spacing: 6) {
                    ForEach(store.cues, id: \.self) { cue in
                        HStack(spacing: 8) {
                            Text("Bar")
                                .font(.ui(12.5))
                                .foregroundStyle(Tokens.inkMuted.color)
                            Stepper(value: Binding(get: { Int(cue.bar) }, set: { store.updateCue(cue, to: TrackCue(bar: UInt32($0), track: cue.track)) }), in: 1...max(1, bars)) {
                                Text("\(cue.bar)").font(.ui(12.5, .semibold)).monospacedDigit().frame(minWidth: 28, alignment: .trailing)
                            }
                            .controlSize(.small)
                            Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(Tokens.inkMuted.color)
                            Picker("Track", selection: Binding(get: { cue.track }, set: { store.updateCue(cue, to: TrackCue(bar: cue.bar, track: $0)) })) {
                                ForEach(Array(tracks.enumerated()), id: \.offset) { i, t in Text(t.name).tag(i) }
                            }
                            .labelsHidden()
                            .frame(width: 190)
                            Button { store.seek(store.document?.barStart(bar: cue.bar) ?? 0) } label: {
                                HubIcon("play", size: 12).frame(width: 22, height: 22).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Go to bar \(cue.bar)")
                            Button { store.removeCue(cue) } label: {
                                HubIcon("trash", size: 12).foregroundStyle(Tokens.inkMuted.color).frame(width: 22, height: 22).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Remove this cue")
                        }
                    }
                }
            }
            Divider()
            HStack {
                Button {
                    store.addCue(bar: store.currentBar, track: store.selectedTrack)
                } label: {
                    Label("Add cue at bar \(store.currentBar)", systemImage: "plus")
                }
                .controlSize(.small)
                .disabled(tracks.isEmpty)
                Spacer()
                Text(tracks.indices.contains(store.selectedTrack) ? "Track: \(tracks[store.selectedTrack].name)" : "")
                    .font(.ui(11.5))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .lineLimit(1)
            }
            Text("Tip: move to the bar where your part changes, select that track in the sidebar, then add the cue.")
                .font(.ui(11.5))
                .foregroundStyle(Tokens.inkMuted.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 440)
    }
}

// MARK: - Zoom

/// − 120 % + for the score; click the percentage for 100 %. Pinch and ⌘+ / ⌘− do the same.
struct ZoomControl: View {
    @Environment(HubStore.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            IconButton(symbol: "minus", label: "Zoom out  ⌘−") { store.zoom -= 0.1 }
                .disabled(store.zoom <= 0.5)
            Button { store.zoom = 1 } label: {
                Text("\(Int((store.zoom * 100).rounded())) %")
                    .font(.ui(12, .medium))
                    .monospacedDigit()
                    .frame(minWidth: 44)
            }
            .buttonStyle(.plain)
            .help("Zoom; click for 100 %  ⌘0")
            .accessibilityLabel("Zoom \(Int((store.zoom * 100).rounded())) percent")
            IconButton(symbol: "plus", label: "Zoom in  ⌘+") { store.zoom += 0.1 }
                .disabled(store.zoom >= 3)
        }
        .padding(.horizontal, 2)
        .background(Tokens.surfaceCanvas.color.opacity(0.7), in: .rect(cornerRadius: Radius.xs))
    }
}
