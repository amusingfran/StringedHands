import StringHubDesign
import SwiftUI

typealias BoardInk = Token

enum FretboardStyle {
    static let timber = BoardInk(name: "neck", light: RGBA(0x5B3B2C), dark: RGBA(0x553A2E))
    static let timberDeep = BoardInk(name: "neck-deep", light: RGBA(0x3A251D), dark: RGBA(0x36251F))
    static let openLane = BoardInk(name: "nut-lane", light: RGBA(0x302627), dark: RGBA(0x272329))
    static let metal = BoardInk(name: "fret-wire", light: RGBA(0xD9CBB5), dark: RGBA(0xBCA997))
    static let pearl = BoardInk(name: "inlay", light: RGBA(0xF3EBDD), dark: RGBA(0xD9D0C2))
    static let wound = BoardInk(name: "wound-string", light: RGBA(0xD6B57A), dark: RGBA(0xC8A66C))
    static let plain = BoardInk(name: "plain-string", light: RGBA(0xEDEFF2), dark: RGBA(0xD5D9DF))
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
    /// Mastery, from box 0 (just missed) to box 5 (fast every time). Red to green through amber,
    /// with lightness stepping too so the order reads without colour.
    static let heat: [BoardInk] = [
        (0xE5484D, 0xFF6B63), (0xF07A3C, 0xFF9356), (0xF2B23A, 0xF8C55A),
        (0xB5CF49, 0xC6E06A), (0x52B36B, 0x6BD58A), (0x1F8F55, 0x3CC97C)
    ].map { (UInt32($0.0), UInt32($0.1)) }.enumerated().map { index, colors in
        BoardInk(name: "heat-\(index)", light: RGBA(colors.0), dark: RGBA(colors.1))
    }
}
