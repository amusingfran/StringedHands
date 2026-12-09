import StringHubDesign
import SwiftUI

struct BoardInk {
    let color: Color
    let light: RGBA
    let dark: RGBA
    init(name: String, light: RGBA, dark: RGBA) {
        self.light = light
        self.dark = dark
        color = Color(nsColor: NSColor(name: NSColor.Name(name)) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: value.r, green: value.g, blue: value.b, alpha: value.a)
        })
    }
}

enum FretboardStyle {
    static let timber = BoardInk(name: "neck", light: RGBA(0x48332E), dark: RGBA(0x382C30))
    static let openLane = BoardInk(name: "nut-lane", light: RGBA(0x302627), dark: RGBA(0x272329))
    static let metal = BoardInk(name: "fret-wire", light: RGBA(0xCEB99D), dark: RGBA(0xBCA997))
    static let ivory = BoardInk(name: "string-label", light: RGBA(0xFFF5E4), dark: RGBA(0xFFF3DE))
    static let noteInk = BoardInk(name: "note-ink", light: RGBA(0x221E26), dark: RGBA(0x17171D))
    static let pitches: [BoardInk] = [
        (0xF5AE98, 0xE8A38F), (0xF9C48F, 0xEBB781), (0xEFD27B, 0xE7C775),
        (0xD9D98B, 0xD3D58A), (0xBDD9A4, 0xB4CA99), (0x9CDEBF, 0x95D4BB),
        (0x94DBD4, 0x8AD0C9), (0x99D7EB, 0x8DCDD9), (0xB4C9F1, 0xA6BDE9),
        (0xC6BBF0, 0xBEB1E5), (0xDEB8E8, 0xD7ABDE), (0xEDB6D0, 0xE1A8C3)
    ].map { (UInt32($0.0), UInt32($0.1)) }.enumerated().map { index, colors in
        BoardInk(name: "pitch-\(index)", light: RGBA(colors.0), dark: RGBA(colors.1))
    }
}
