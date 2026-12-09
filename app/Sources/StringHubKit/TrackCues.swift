import Foundation

/// "From this bar on, show this track": the player switches the score to the cue's track when the
/// cursor reaches its bar (rhythm part, then the solo). Kept beside the tab as `Song.cues.md`:
///
///     # Track cues
///     - bar 1 · track 5 · Nashville Guitar
///     - bar 33 · track 8 · Guthrie Govan - Distorted Lead
///
/// The track number (1-based) is what counts; the name is there for people reading the file.
public struct TrackCue: Equatable, Hashable, Sendable {
    /// 1-based score bar.
    public var bar: UInt32
    /// 0-based track.
    public var track: Int

    public init(bar: UInt32, track: Int) {
        self.bar = bar
        self.track = track
    }
}

public enum TrackCueFile {
    public static func url(forTab tab: URL) -> URL {
        tab.deletingPathExtension().appendingPathExtension("cues.md")
    }

    /// Cues in `text`, sorted by bar, one per bar (the last line for a bar wins).
    public static func parse(_ text: String) -> [TrackCue] {
        var byBar: [UInt32: Int] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces).lowercased()
            guard l.hasPrefix("-") else { continue }
            let fields = l.dropFirst().split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }
            var bar: UInt32?, track: Int?
            for f in fields {
                let words = f.split(separator: " ")
                guard words.count >= 2, let n = Int(words[1]) else { continue }
                if words[0] == "bar", n >= 1 { bar = UInt32(n) }
                if words[0] == "track", n >= 1 { track = n - 1 }
            }
            if let bar, let track { byBar[bar] = track }
        }
        return byBar.map { TrackCue(bar: $0.key, track: $0.value) }.sorted { $0.bar < $1.bar }
    }

    public static func text(_ cues: [TrackCue], names: [String]) -> String {
        var s = "# Track cues\n\n"
        for c in cues.sorted(by: { $0.bar < $1.bar }) {
            let name = names.indices.contains(c.track) ? " · \(names[c.track])" : ""
            s += "- bar \(c.bar) · track \(c.track + 1)\(name)\n"
        }
        return s
    }

    /// The cue in force at `bar`: the last one at or before it.
    public static func active(_ cues: [TrackCue], at bar: UInt32) -> TrackCue? {
        cues.last { $0.bar <= bar }
    }
}
