import StringHubDesign
import SwiftUI

struct AppearanceSettings: View {
    private let preferences = ThemePreferences.shared
    private var choice: ThemeChoice { preferences.choice }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Match the system", isOn: Binding(get: { choice.fixed == nil }, set: { follow in
                var updated = choice
                updated.fixed = follow ? nil : choice.theme(dark: scheme == .dark)
                preferences.apply(updated)
            }))
            group("Light finish", dark: false)
            group("Dark finish", dark: true)
        }
        .padding(22)
        .foregroundStyle(Tokens.inkPrimary.color)
        .background(Tokens.surfaceCanvas.color)
    }

    @Environment(\.colorScheme) private var scheme
    private func group(_ title: String, dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.hub(15, .semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 10)], alignment: .leading, spacing: 12) {
                ForEach(StudioTheme.allCases.filter { $0.isDark == dark }) { theme in
                    let selected = choice.fixed == nil ? choice.theme(dark: dark) == theme : choice.fixed == theme
                    Button {
                        var updated = choice
                        if updated.fixed != nil { updated.fixed = theme }
                        if dark { updated.dark = theme } else { updated.light = theme }
                        preferences.apply(updated)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 5) {
                                    ForEach([Tokens.hueToday, Tokens.hueMethods, Tokens.hueStats], id: \.name) { token in
                                        Capsule().fill(theme.color(token)).frame(width: 12, height: 3)
                                    }
                                }.padding(6).background(theme.color(Tokens.surfacePanel))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Aa").font(.display(18)).foregroundStyle(theme.color(Tokens.inkPrimary))
                                    Capsule().fill(theme.color(Tokens.ctaFill)).frame(width: 23, height: 4)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(7).frame(height: 52)
                            .background(theme.color(Tokens.surfaceCanvas), in: .rect(cornerRadius: Radius.sm))
                            .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(
                                selected ? Tokens.ctaFill.color : Tokens.borderStrong.color, lineWidth: selected ? 2 : 1))
                            HStack(spacing: 4) {
                                if selected { HubIcon("check", size: 13) }
                                Text(theme.title).font(.hub(13, selected ? .semibold : .regular))
                            }
                        }
                    }.buttonStyle(.plain)
                        .accessibilityLabel(theme.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}
