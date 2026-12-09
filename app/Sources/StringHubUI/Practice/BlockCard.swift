import AppKit
import StringHubDesign
import StringHubKit
import SwiftUI

/// DESIGN v3: end-of-block card, 410 pt, floating with 12 pt radius and chromatic feedback.
/// A 10 s countdown stops at the first click or key; otherwise it saves the tempo and advances.
struct BlockCardView: View {
    @Environment(SessionStore.self) private var s
    @FocusState private var noteFocused: Bool
    @State private var drained = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var s = s
        if let card = s.card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    HubBadgeIcon("checkmark.circle", hue: Tokens.statusOK, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Block complete").font(.ui(11.5, .semibold)).foregroundStyle(Tokens.statusOK.color)
                        Text(card.title).font(.hub(TypeScale.body, .semibold)).lineLimit(1)
                    }
                    Spacer()
                    Text("\(card.minutes) min")
                        .font(.hub(TypeScale.small, .medium))
                        .foregroundStyle(Tokens.inkMuted.color)
                }

                if !card.engaged {
                    Capsule().fill(Tokens.hueRoutines.color)
                        .frame(height: 3)
                        .scaleEffect(x: drained ? 0 : 1, anchor: .leading)
                        .onAppear {
                            drained = false
                            withAnimation(reduceMotion ? nil : .linear(duration: 10)) { drained = true }
                        }
                        .task(id: card.shownAt) {
                            try? await Task.sleep(for: .seconds(10))
                            if !Task.isCancelled, s.card?.engaged == false { s.closeCard() }
                        }
                        .accessibilityLabel("Saves itself in 10 seconds")
                }

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Reached tempo").font(.hub(TypeScale.small, .medium))
                        if let start = s.blockTargetBPM {
                            Text("Target \(start) bpm").font(.ui(11.5)).foregroundStyle(Tokens.inkMuted.color)
                        }
                    }
                    Spacer()
                    if let start = s.blockTargetBPM, card.bpm > start {
                        Text("+\(card.bpm - start) bpm")
                            .font(.ui(12, .semibold))
                            .foregroundStyle(Tokens.statusOK.color)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Tokens.statusOK.wash().color, in: Capsule())
                    }
                    Stepper(value: Binding(get: { s.card?.bpm ?? 0 }, set: { engage(); s.card?.bpm = $0 }), in: 20...400) {
                        Text("\(card.bpm) bpm").font(.hub(TypeScale.heading, .semibold))
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Cleanliness (keys 1 to 5)").font(.hub(TypeScale.small, .medium)).foregroundStyle(Tokens.inkMuted.color)
                    HStack(spacing: 6) {
                        ForEach(1...5, id: \.self) { n in
                            let on = card.rating == n
                            Button { engage(); s.card?.rating = n } label: {
                                Text("\(n)")
                                    .font(.hub(TypeScale.body, on ? .semibold : .medium))
                                    .foregroundStyle(on ? Tokens.ctaFill.color : Tokens.inkPrimary.color)
                                    .frame(maxWidth: .infinity, minHeight: 30)
                                    .background(on ? Tokens.washToday.color : Tokens.surfaceCanvas.color, in: .rect(cornerRadius: Radius.xs))
                                    .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(on ? Tokens.ctaFill.color : Tokens.borderStrong.color, lineWidth: on ? 1.5 : 1))
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [])
                            .accessibilityLabel("Clean \(n) of 5")
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }

                TextField("Note or reminder for next session…", text: Binding(get: { s.card?.note ?? "" }, set: { engage(); s.card?.note = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .focused($noteFocused)
                    .onChange(of: noteFocused) { _, f in if f { engage() } }

                HStack {
                    Button("+5 min", systemImage: "arrow.counterclockwise") { s.closeCard(repeatMinutes: 5) }
                        .buttonStyle(.link)
                        .help("Repeat this block for 5 more minutes")
                    Spacer()
                    PrimaryButton(
                        title: s.view.map { $0.index + 1 < $0.count } == true ? "Next block" : "End session",
                        shortcut: "↩"
                    ) { s.closeCard() }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(18)
            .frame(width: 410)
            .hubFloating(radius: Radius.lg)
            .onTapGesture { engage() }
            .onKeyPress { _ in engage(); return .ignored }
            .onKeyPress(.upArrow) { engage(); s.card?.bpm += 1; return .handled }
            .onKeyPress(.downArrow) { engage(); s.card?.bpm -= 1; return .handled }
        }
    }

    private func engage() { if s.card?.engaged == false { s.card?.engaged = true } }
}
