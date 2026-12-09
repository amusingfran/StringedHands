import AppKit
import StringHubDesign
import StringHubKit
import SwiftUI

/// Right column, 290 pt (DESIGN v3): Today · Notes · Reminders as an inset segmented control with
/// colored headers, zero "Free practice" strings, and plain Markdown files as source of truth.
struct NotebookColumn: View {
    @Environment(SessionStore.self) private var s
    @AppStorage("notebookTab") private var tab = Tab.today

    enum Tab: String, CaseIterable, Identifiable {
        case today, notes, reminders
        var id: String { rawValue }
        var title: String {
            switch self {
            case .today: "Today"
            case .notes: "Notes"
            case .reminders: "Reminders"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HubSegmented(selection: $tab, options: Tab.allCases.map { ($0, $0.title) }, height: 30)
                .padding(12)
            Hairline()
            switch tab {
            case .today: TodayTab()
            case .notes: NotesTab()
            case .reminders: RemindersTab()
            }
        }
        .background(Tokens.surfacePanel.color)
    }
}

/// Today's journal file, editable as text.
private struct TodayTab: View {
    @Environment(SessionStore.self) private var s
    @State private var text = ""
    @State private var loaded = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HubIcon("calendar", size: 15, filled: true).foregroundStyle(Tokens.hueToday.color)
                Text(longDate(date: s.today)).font(.hub(TypeScale.small, .semibold))
                Spacer()
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s.journal.dayPath(date: s.today))])
                } label: {
                    HubIcon("folder", size: 15).foregroundStyle(Tokens.inkMuted.color)
                }
                .buttonStyle(.borderless)
                .help("Show in Finder")
                .accessibilityLabel("Show in Finder")
            }
            TextEditor(text: $text)
                .font(.hub(TypeScale.small))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Tokens.surfaceFloating.color, in: .rect(cornerRadius: Radius.sm))
                .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Tokens.borderHairline.color, lineWidth: 1))
                .focused($editing)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Next time: …")
                            .font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                            .padding(.top, 9).padding(.leading, 13).allowsHitTesting(false)
                    }
                }
        }
        .padding(12)
        .onAppear(perform: load)
        .onChange(of: s.journalVersion) { _, _ in if !editing { load() } }
        .onChange(of: editing) { _, e in if !e { save() } }
        .onDisappear(perform: save)
    }

    private func load() {
        text = (try? s.journal.day(date: s.today)) ?? ""
        loaded = text
    }

    private func save() {
        guard text != loaded else { return }
        let body = text
        s.write { try $0.saveDay(date: s.today, body: body) }
        loaded = body
    }
}

/// Notes for the open resource (or general session notes), plus its practice history.
private struct NotesTab: View {
    @Environment(SessionStore.self) private var s
    @State private var text = ""
    @State private var loaded = ""
    @State private var history: [HistoryItem] = []
    @FocusState private var editing: Bool

    private var resource: String { s.currentResource ?? "Session notes" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HubIcon("note.text", size: 15, filled: true).foregroundStyle(Tokens.hueTabs.color)
                Text(resource).font(.hub(TypeScale.small, .semibold)).lineLimit(1)
            }
            TextEditor(text: $text)
                .font(.hub(TypeScale.small))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Tokens.surfaceFloating.color, in: .rect(cornerRadius: Radius.sm))
                .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Tokens.borderHairline.color, lineWidth: 1))
                .focused($editing)
                .frame(minHeight: 160)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Fingerings, hard passages, tone notes…")
                            .font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                            .padding(.top, 9).padding(.leading, 13).allowsHitTesting(false)
                    }
                }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    HubIcon("chart.bar", size: 14, filled: true).foregroundStyle(Tokens.hueStats.color)
                    Text("History").font(.hub(TypeScale.small, .semibold))
                }
                if history.isEmpty {
                    Text("No logged sessions for this piece yet.").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                        GridRow {
                            Text("Date")
                            Text("Min").gridColumnAlignment(.trailing)
                            Text("Max BPM").gridColumnAlignment(.trailing)
                        }
                        .font(.ui(11.5, .semibold)).foregroundStyle(Tokens.inkMuted.color)
                        ForEach(history, id: \.date) { h in
                            GridRow {
                                Text(h.date)
                                Text("\(h.minutes)")
                                Text(h.maxBpm.map { "\($0)" } ?? "—")
                                    .foregroundStyle(h.maxBpm != nil ? Tokens.hueTabs.color : Tokens.inkMuted.color)
                            }
                            .font(.hub(TypeScale.small))
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tokens.surfaceFloating.color, in: .rect(cornerRadius: Radius.sm))
            .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Tokens.borderHairline.color, lineWidth: 1))

            Spacer(minLength: 0)
        }
        .padding(12)
        .onAppear(perform: load)
        .onChange(of: resource) { old, _ in save(for: old); load() }
        .onChange(of: s.journalVersion) { _, _ in if !editing { load() } }
        .onChange(of: editing) { _, e in if !e { save(for: resource) } }
        .onDisappear { save(for: resource) }
    }

    private func load() {
        text = (try? s.journal.notes(resource: resource)) ?? ""
        loaded = text
        history = (try? s.journal.history(resource: resource, limit: 10)) ?? []
    }

    private func save(for r: String) {
        guard text != loaded else { return }
        let body = text
        s.write { try $0.saveNotes(resource: r, body: body, date: s.today) }
        loaded = body
    }
}

private struct RemindersTab: View {
    @Environment(SessionStore.self) private var s
    @State private var items: [ReminderItem] = []
    @State private var draft = ""
    @State private var showDone = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                TextField("New reminder…", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.hub(TypeScale.small))
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(Tokens.surfaceFloating.color, in: .rect(cornerRadius: Radius.xs))
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(Tokens.borderStrong.color, lineWidth: 1))
                    .onSubmit(add)
                Button(action: add) {
                    HubIcon("plus", size: 14).foregroundStyle(Tokens.ctaInk.color)
                        .frame(width: 28, height: 28)
                        .background(Tokens.ctaFill.color, in: .rect(cornerRadius: Radius.xs))
                }
                .buttonStyle(.plain)
                .help("Add reminder")
                .accessibilityLabel("Add reminder")
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    let pending = items.filter { !$0.done }
                    if pending.isEmpty {
                        Text("Nothing pending.").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                    }
                    ForEach(pending, id: \.line) { row($0) }
                    let done = items.filter(\.done)
                    if !done.isEmpty {
                        DisclosureGroup("Done (\(done.count))", isExpanded: $showDone) {
                            VStack(alignment: .leading, spacing: 8) { ForEach(done, id: \.line) { row($0) } }.padding(.top, 6)
                        }
                        .font(.hub(TypeScale.small))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .onAppear(perform: load)
        .onChange(of: s.journalVersion) { _, _ in load() }
    }

    private func row(_ r: ReminderItem) -> some View {
        Button {
            s.write { try $0.setDone(line: r.line, done: !r.done) }
        } label: {
            HStack(alignment: .top, spacing: 8) {
                HubCheckbox(done: r.done).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.text).font(.hub(TypeScale.small, .medium))
                        .strikethrough(r.done).foregroundStyle(r.done ? Tokens.inkMuted.color : Tokens.inkPrimary.color)
                        .multilineTextAlignment(.leading)
                    let meta = [r.resource, r.date].compactMap { $0 }.joined(separator: " · ")
                    if !meta.isEmpty { Text(meta).font(.ui(11.5)).foregroundStyle(Tokens.inkMuted.color) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(r.done ? .isSelected : [])
        .accessibilityLabel(r.text)
        .accessibilityHint(r.done ? "Mark as pending" : "Mark as done")
    }

    private func load() { items = (try? s.journal.reminders()) ?? [] }

    private func add() {
        let t = draft.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        s.write { _ = try $0.addReminder(text: t, resource: s.currentResource, date: s.today) }
        draft = ""
    }
}
