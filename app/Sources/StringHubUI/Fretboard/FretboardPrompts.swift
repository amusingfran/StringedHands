import AVFoundation
import AudioCore
import CoreText
import StringHubDesign
import SwiftUI

/// One note on a five-line staff, with the clef guitar or bass music uses (treble or bass, "8" below).
struct StaffPrompt: View {
    let midi: Int
    let flat: Bool
    let bass: Bool
    var color: Color = Tokens.inkPrimary.color

    var body: some View {
        Canvas { ctx, size in
            let sp: CGFloat = 16
            let bottom = size.height / 2 + 2 * sp
            let left: CGFloat = 8, right = size.width - 8
            var lines = Path()
            for i in 0..<5 {
                let y = bottom - CGFloat(i) * sp
                lines.move(to: CGPoint(x: left, y: y)); lines.addLine(to: CGPoint(x: right, y: y))
            }
            ctx.stroke(lines, with: .color(color.opacity(0.75)), lineWidth: 1.2)

            let font = MusicFont.bravuraAvailable ? CTFontCreateWithName("Bravura" as CFString, sp * 4, nil) : nil
            // Clef: its origin sits on the line it names (G: second line, F: fourth line).
            let clefY = bottom - (bass ? 3 : 1) * sp
            if let font, let clef = Self.glyph(bass ? 0xE064 : 0xE052, font: font, at: CGPoint(x: left + 8, y: clefY)) {
                ctx.fill(clef, with: .color(color))
            } else {
                ctx.draw(Text(bass ? "𝄢" : "𝄞").font(.system(size: sp * 4)), at: CGPoint(x: left + 22, y: bottom - 2 * sp))
            }

            let s = StaffMath.step(midi: midi, flat: flat, bass: bass)
            let x = size.width * 0.62
            let y = bottom - CGFloat(s) * sp / 2
            var ledgers = Path()
            if s <= -2 { for k in stride(from: -2, through: s, by: -2) { Self.ledger(&ledgers, x: x, y: bottom - CGFloat(k) * sp / 2, sp: sp) } }
            if s >= 10 { for k in stride(from: 10, through: s, by: 2) { Self.ledger(&ledgers, x: x, y: bottom - CGFloat(k) * sp / 2, sp: sp) } }
            ctx.stroke(ledgers, with: .color(color.opacity(0.75)), lineWidth: 1.4)

            let black = !Theory.naturals.contains(midi % 12)
            if let font {
                if let head = Self.glyph(0xE0A4, font: font, at: CGPoint(x: x - sp * 0.6, y: y)) { ctx.fill(head, with: .color(color)) }
                if black, let acc = Self.glyph(flat ? 0xE260 : 0xE262, font: font, at: CGPoint(x: x - sp * 2.0, y: y)) {
                    ctx.fill(acc, with: .color(color))
                }
            } else {
                ctx.fill(Path(ellipseIn: CGRect(x: x - sp * 0.6, y: y - sp * 0.42, width: sp * 1.2, height: sp * 0.84)), with: .color(color))
                if black { ctx.draw(Text(flat ? "♭" : "♯").font(.system(size: sp * 1.6)), at: CGPoint(x: x - sp * 1.5, y: y)) }
            }
            // Stem: up on the lower half of the staff, down from the middle line.
            var stem = Path()
            if s < 4 {
                stem.move(to: CGPoint(x: x + sp * 0.56, y: y - 1)); stem.addLine(to: CGPoint(x: x + sp * 0.56, y: y - sp * 3.5))
            } else {
                stem.move(to: CGPoint(x: x - sp * 0.56, y: y + 1)); stem.addLine(to: CGPoint(x: x - sp * 0.56, y: y + sp * 3.5))
            }
            ctx.stroke(stem, with: .color(color), lineWidth: 1.5)
        }
        .accessibilityElement()
        .accessibilityLabel("A note on the staff")
    }

    private static func ledger(_ p: inout Path, x: CGFloat, y: CGFloat, sp: CGFloat) {
        p.move(to: CGPoint(x: x - sp * 1.1, y: y)); p.addLine(to: CGPoint(x: x + sp * 1.1, y: y))
    }

    /// A SMuFL glyph as a path, with its origin (left edge, baseline) at `at`.
    private static func glyph(_ code: UniChar, font: CTFont, at: CGPoint) -> Path? {
        var c = code, g: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(font, &c, &g, 1), let cg = CTFontCreatePathForGlyph(font, g, nil) else { return nil }
        var t = CGAffineTransform(translationX: at.x, y: at.y).scaledBy(x: 1, y: -1)
        guard let moved = cg.copy(using: &t) else { return nil }
        return Path(moved)
    }
}

/// A short tab phrase: played notes turn green, the next one is lit.
struct TabPhrasePrompt: View {
    let notes: [BoardPosition]
    let step: Int
    let strings: Int

    var body: some View {
        Canvas { ctx, size in
            let gap: CGFloat = 20
            let topY = (size.height - CGFloat(strings - 1) * gap) / 2
            var lines = Path()
            for i in 0..<strings {
                let y = topY + CGFloat(i) * gap
                lines.move(to: CGPoint(x: 40, y: y)); lines.addLine(to: CGPoint(x: size.width - 10, y: y))
            }
            ctx.stroke(lines, with: .color(Tokens.inkMuted.color.opacity(0.55)), lineWidth: 1.2)
            for (i, ch) in ["T", "A", "B"].enumerated() {
                ctx.draw(Text(ch).font(.display(15, .bold)).foregroundStyle(Tokens.inkMuted.color),
                         at: CGPoint(x: 22, y: topY + CGFloat(strings - 1) * gap / 2 + CGFloat(i - 1) * 17))
            }
            let span = (size.width - 90) / CGFloat(max(1, notes.count))
            for (i, n) in notes.enumerated() {
                let x = 70 + span * (CGFloat(i) + 0.5)
                let y = topY + CGFloat(strings - 1 - n.row) * gap
                let done = i < step, now = i == step
                let fill: Color = done ? Tokens.statusOK.color : now ? Tokens.hueTabs.color : Tokens.surfaceFloating.color
                let r = CGRect(x: x - 16, y: y - 13, width: 32, height: 26)
                ctx.fill(Path(roundedRect: r, cornerRadius: 8), with: .color(fill))
                ctx.draw(Text("\(n.fret)").font(.display(17, .bold)).foregroundStyle(done || now ? Color.white : Tokens.inkPrimary.color),
                         at: CGPoint(x: x, y: y))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Tab: " + notes.map { "string \(strings - $0.row) fret \($0.fret)" }.joined(separator: ", "))
    }
}

/// Speaks prompts so the eyes can stay on the instrument.
@MainActor
final class BoardVoice {
    static let shared = BoardVoice()
    private let synth = AVSpeechSynthesizer()

    func say(_ text: String, latin: Bool) {
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: latin ? "es-ES" : "en-US")
        u.rate = 0.5
        synth.speak(u)
    }

    func stop() { synth.stopSpeaking(at: .immediate) }
}
