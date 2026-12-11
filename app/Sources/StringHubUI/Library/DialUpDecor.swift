import StringHubDesign
import SwiftUI

// Dial-up 2003: Home dressed as a personal homepage. Only drawn while that finish is on; nothing moves,
// so the idle CPU stays at zero (no marquee, no blinking).

/// The sparkle tile behind Home.
struct DialUpTile: View {
    var body: some View {
        if let img = ThemeArt.image("dialup", "tile") {
            Image(nsImage: img).resizable(resizingMode: .tile).ignoresSafeArea()
        } else {
            Color(red: 0.9, green: 0.88, blue: 0.98)
        }
    }
}

/// "Welcome to my guitar homepage!!!": chrome guitar, WordArt title, construction sign, hit counter.
struct DialUpBanner: View {
    private let visits = max(1, UserDefaults.standard.integer(forKey: "visits"))

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 18) {
                art("guitar", size: 104)
                VStack(spacing: 6) {
                    WordArt(text: "~*~ Welcome to my Guitar Homepage!!! ~*~", size: 30)
                    Text("est. 2003 · practice log · tabs · links · guestbook")
                        .font(.custom("Verdana", size: 11))
                        .foregroundStyle(Color(red: 0.2, green: 0.2, blue: 0.2))
                    HitCounter(visits: visits)
                }
                .frame(maxWidth: .infinity)
                VStack(spacing: 4) {
                    art("construction", size: 96)
                    Text("Always under construction.\nPractice anyway!")
                        .font(.custom("Comic Sans MS", size: 11).bold())
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Color(red: 0.8, green: 0, blue: 0))
                }
            }
            RainbowRule()
        }
        .padding(14)
        .background(Color.white.opacity(0.82))
        .overlay(Rectangle().strokeBorder(Color(red: 0.0, green: 0.0, blue: 0.5), style: StrokeStyle(lineWidth: 2, dash: [6, 3])))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Welcome to my guitar homepage. You are visitor number \(visits).")
    }

    @ViewBuilder private func art(_ name: String, size: CGFloat) -> some View {
        if let img = ThemeArt.image("dialup", name) {
            Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: size, height: size)
        }
    }
}

/// Rainbow gradient text with a hard drop shadow, the WordArt way.
struct WordArt: View {
    let text: String
    let size: CGFloat

    var body: some View {
        Text(text)
            .font(.custom("Comic Sans MS", size: size).bold())
            .foregroundStyle(LinearGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple], startPoint: .leading, endPoint: .trailing))
            .shadow(color: .black.opacity(0.55), radius: 0, x: 2, y: 2)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.6)
    }
}

/// "You are visitor #000042", in green digits on black cells.
struct HitCounter: View {
    let visits: Int

    var body: some View {
        HStack(spacing: 6) {
            Text("You are visitor #").font(.custom("Verdana", size: 11).bold())
            HStack(spacing: 2) {
                ForEach(Array(String(format: "%06d", visits % 1_000_000).enumerated()), id: \.offset) { _, ch in
                    Text(String(ch))
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.3, green: 1, blue: 0.3))
                        .frame(width: 14, height: 20)
                        .background(Color.black)
                }
            }
            .padding(2)
            .background(Color(white: 0.55))
        }
        .foregroundStyle(.black)
    }
}

struct RainbowRule: View {
    var body: some View {
        LinearGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple], startPoint: .leading, endPoint: .trailing)
            .frame(height: 4)
            .accessibilityHidden(true)
    }
}

/// The row of 88×31 buttons at the bottom of every homepage, and a footer.
struct DialUpFooter: View {
    @AppStorage("showRightColumn") private var showNotebook = false

    var body: some View {
        VStack(spacing: 10) {
            RainbowRule()
            FlowBadges {
                Badge88(top: "BEST VIEWED", bottom: "800 × 600", fill: [Color(red: 0, green: 0, blue: 0.5), .blue], ink: .yellow)
                Badge88(top: "Y2K", bottom: "COMPLIANT", fill: [Color(white: 0.92), Color(white: 0.7)], ink: Color(red: 0.75, green: 0, blue: 0))
                Badge88(top: "NO", bottom: "SUBSCRIPTIONS", fill: [Color(red: 0.8, green: 0, blue: 0), Color(red: 0.45, green: 0, blue: 0)], ink: .white)
                Badge88(top: "MADE WITH", bottom: "♥ & DISTORTION", fill: [.black, Color(white: 0.2)], ink: Color(red: 1, green: 0.2, blue: 0.8))
                Button { showNotebook = true } label: {
                    Badge88(top: "SIGN MY", bottom: "GUESTBOOK", fill: [Color(red: 0.4, green: 0, blue: 0.6), Color(red: 0.7, green: 0.2, blue: 0.9)], ink: .white)
                }
                .buttonStyle(.plain)
                .help("Opens your notebook")
                Badge88(top: "POWERED BY", bottom: "RUST + SWIFT", fill: [.orange, Color(red: 0.75, green: 0.3, blue: 0)], ink: .black)
                Badge88(top: "BUILT LISTENING", bottom: "TO RIFFS", fill: [Color(red: 0, green: 0.5, blue: 0.5), Color(red: 0, green: 0.3, blue: 0.35)], ink: .white)
            }
            Text("© 2003 my guitar homepage · best viewed with headphones · no frames were harmed")
                .font(.custom("Verdana", size: 10))
                .foregroundStyle(Color(red: 0.2, green: 0.2, blue: 0.2))
        }
        .padding(12)
        .background(Color.white.opacity(0.82))
    }
}

/// An 88×31 button with a bevelled edge.
struct Badge88: View {
    let top: String
    let bottom: String
    let fill: [Color]
    let ink: Color

    var body: some View {
        VStack(spacing: 0) {
            Text(top).font(.custom("Verdana", size: 7.5).bold())
            Text(bottom).font(.custom("Verdana", size: 8.5).bold())
        }
        .foregroundStyle(ink)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(width: 88, height: 31)
        .background(LinearGradient(colors: fill, startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .topLeading) {
            // Light top-left edge, dark bottom-right edge.
            ZStack {
                Rectangle().stroke(Color.white.opacity(0.8), lineWidth: 1).offset(x: -0.5, y: -0.5)
                Rectangle().stroke(Color.black.opacity(0.6), lineWidth: 1).offset(x: 0.5, y: 0.5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(top) \(bottom)")
    }
}

/// Badges wrap onto as many rows as they need.
struct FlowBadges<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88, maximum: 88), spacing: 6)], spacing: 6) { content }
    }
}
