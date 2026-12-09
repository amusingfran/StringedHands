import AppKit
import StringHubDesign
import StringHubKit
import SwiftUI

/// ⌘K: 580 pt command palette at 18 % from the top. Every item shows its colored Phosphor icon and
/// highlights with a translucent wash of its section hue when selected.
struct SearchPanel: View {
    @Environment(LibraryModel.self) private var lib
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    private var results: [LibraryItem] {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            return lib.recentExisting.compactMap { p in lib.search(lib.titleOf(p)).first { $0.path == p && $0.anchor == nil } }
        }
        return lib.search(query)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Tokens.scrimBackdrop.color
                    .contentShape(Rectangle())
                    .onTapGesture { close() }
                    .accessibilityHidden(true)
                panel
                    .frame(width: 580)
                    .padding(.top, geo.size.height * 0.18)
            }
        }
        .onAppear {
            if let seed = lib.searchSeed { query = seed; lib.searchSeed = nil }
            focused = true
            lib.refresh()
        }
    }

    private var panel: some View {
        let items = results
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                HubIcon("magnifyingglass", size: 18)
                    .foregroundStyle(Tokens.hueToday.color)
                TextField("Search tabs, methods, videos, journal…  (#tag)", text: $query)
                    .textFieldStyle(.plain)
                    .font(.hub(TypeScale.heading, .medium))
                    .focused($focused)
                    .onSubmit { openSelected(items, split: NSEvent.modifierFlags.contains(.option)) }
                    .onKeyPress(.downArrow) { move(1, items.count); return .handled }
                    .onKeyPress(.upArrow) { move(-1, items.count); return .handled }
                    .onKeyPress(.escape) { close(); return .handled }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.option) else { return .ignored }
                        openSelected(items, split: true)
                        return .handled
                    }
                    .onChange(of: query) { selected = 0 }
                    .accessibilityLabel("Search the library")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        HubIcon("xmark", size: 14).foregroundStyle(Tokens.inkMuted.color)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            if !items.isEmpty {
                Hairline()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            Color.clear.frame(height: 4)
                            ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                                row(it, selected: i == selected)
                                    .id(i)
                                    .onTapGesture { selected = i; openSelected(items, split: NSEvent.modifierFlags.contains(.option)) }
                            }
                            Color.clear.frame(height: 4)
                        }
                    }
                    .frame(height: min(CGFloat(items.count) * 38 + 12, 380))
                    .onChange(of: selected) { proxy.scrollTo(selected, anchor: nil) }
                }
            } else if !query.isEmpty {
                Hairline()
                Text(lib.store == nil ? "The library is still opening…" : "Nothing matches “\(query)”.")
                    .font(.hub(TypeScale.small))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            Hairline()
            HStack(spacing: 14) {
                hint("↑↓", "move")
                hint("↩", "open")
                hint("⌥↩", "open beside")
                hint("esc", "close")
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(height: 36)
            .background(Tokens.surfacePanel.color.opacity(0.45))
        }
        .hubFloating(radius: Radius.lg)
        .clipShape(.rect(cornerRadius: Radius.lg))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private func row(_ it: LibraryItem, selected: Bool) -> some View {
        let hue = it.kind.hue
        return HStack(spacing: 10) {
            HubIcon(it.kind.symbol, size: 16, filled: true)
                .frame(width: 20)
                .foregroundStyle(hue.color)
            Text(it.title)
                .font(.hub(TypeScale.body, selected ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 12)
            Text(it.kind.label)
                .font(.ui(11.5, .semibold))
                .foregroundStyle(hue.color)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(hue.wash().color, in: Capsule())
            Text(it.location)
                .font(.hub(TypeScale.small))
                .foregroundStyle(Tokens.inkMuted.color)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(selected ? hue.wash(lightAlpha: 0.16, darkAlpha: 0.24).color : .clear, in: .rect(cornerRadius: Radius.sm))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(hue.color.opacity(0.26), lineWidth: 1)
            }
        }
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(it.title), \(it.kind.label), \(it.location)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func hint(_ key: String, _ what: String) -> some View {
        HStack(spacing: 5) {
            Text(key).font(.ui(12, .semibold))
                .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                .background(Tokens.surfaceSubtle.color, in: .rect(cornerRadius: Radius.xs))
                .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(Tokens.borderStrong.color, lineWidth: 1))
            Text(what).font(.hub(TypeScale.small))
        }
        .foregroundStyle(Tokens.inkMuted.color)
    }

    private func move(_ d: Int, _ n: Int) {
        guard n > 0 else { return }
        selected = (selected + d + n) % n
    }

    private func openSelected(_ items: [LibraryItem], split: Bool) {
        guard items.indices.contains(selected) else { return }
        let it = items[selected]
        close()
        lib.open(it, inSplit: split)
    }

    private func close() { lib.showSearch = false }
}
