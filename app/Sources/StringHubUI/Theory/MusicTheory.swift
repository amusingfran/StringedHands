import Foundation

// Chords, scales and modes for the reference pages: spelling, formulas and guitar voicings.
// Pitch classes are 0…11 from C. Everything here is pure and tested (TheoryTests).

enum Theory {
    static let letters = ["C", "D", "E", "F", "G", "A", "B"]
    /// Pitch class of each natural letter.
    static let naturals = [0, 2, 4, 5, 7, 9, 11]

    /// The twelve roots as a guitarist names them.
    static let roots: [(name: String, pc: Int)] = [
        ("C", 0), ("C♯", 1), ("D", 2), ("E♭", 3), ("E", 4), ("F", 5),
        ("F♯", 6), ("G", 7), ("A♭", 8), ("A", 9), ("B♭", 10), ("B", 11),
    ]

    /// Spell `pc` as the given letter (0 = C … 6 = B) with the accidentals it needs.
    static func spell(_ pc: Int, letter: Int) -> String {
        let l = ((letter % 7) + 7) % 7
        var d = ((pc - naturals[l]) % 12 + 12) % 12
        if d > 6 { d -= 12 }
        let acc: String
        switch d {
        case 0: acc = ""
        case 1: acc = "♯"
        case 2: acc = "𝄪"
        case -1: acc = "♭"
        case -2: acc = "𝄫"
        default: acc = d > 0 ? String(repeating: "♯", count: d) : String(repeating: "♭", count: -d)
        }
        return letters[l] + acc
    }

    static func letterIndex(of rootName: String) -> Int { letters.firstIndex(of: String(rootName.prefix(1))) ?? 0 }

    /// A plain name for a pitch class, sharps or flats.
    static func name(_ pc: Int, flats: Bool = false) -> String {
        let s = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        let f = ["C", "D♭", "D", "E♭", "E", "F", "G♭", "G", "A♭", "A", "B♭", "B"]
        return (flats ? f : s)[((pc % 12) + 12) % 12]
    }
}

/// One step of a formula: semitones above the root and its degree (1…13) with an alteration.
struct Degree: Hashable {
    let semitones: Int
    let degree: Int
    var label: String {
        let natural = [1: 0, 2: 2, 3: 4, 4: 5, 5: 7, 6: 9, 7: 11, 9: 14, 11: 17, 13: 21][degree] ?? 0
        let d = semitones - natural
        let acc = d == 0 ? "" : d > 0 ? String(repeating: "♯", count: d) : String(repeating: "♭", count: -d)
        return degree == 1 ? "R" : acc + String(degree)
    }
    /// How it reads in a chord or scale: root, third, fifth, seventh, colour (extensions and the rest).
    var role: Role {
        switch degree {
        case 1: .root
        case 3: .third
        case 5: .fifth
        case 7: .seventh
        default: .colour
        }
    }
    enum Role { case root, third, fifth, seventh, colour }
}

private func degrees(_ spec: String) -> [Degree] {
    // "1 3 5 b7 9" → semitones and degrees.
    spec.split(separator: " ").map { tok in
        var t = Substring(tok)
        var shift = 0
        while let c = t.first, c == "b" || c == "#" {
            shift += c == "b" ? -1 : 1
            t = t.dropFirst()
        }
        let deg = Int(t) ?? 1
        let natural = [1: 0, 2: 2, 3: 4, 4: 5, 5: 7, 6: 9, 7: 11, 9: 14, 11: 17, 13: 21][deg] ?? 0
        return Degree(semitones: natural + shift, degree: deg)
    }
}

struct ChordQuality: Identifiable, Hashable {
    let id: String
    let name: String
    /// What goes after the root: "", "m", "maj7", "m7♭5"…
    let symbol: String
    let formula: [Degree]
    let family: Family
    enum Family: String, CaseIterable { case triads = "Triads", sevenths = "Sevenths", suspended = "Sus & add", extended = "Extended" }

    init(_ id: String, _ name: String, _ symbol: String, _ spec: String, _ family: Family) {
        self.id = id; self.name = name; self.symbol = symbol; self.formula = degrees(spec); self.family = family
    }

    static let all: [ChordQuality] = [
        .init("maj", "Major", "", "1 3 5", .triads),
        .init("min", "Minor", "m", "1 b3 5", .triads),
        .init("dim", "Diminished", "°", "1 b3 b5", .triads),
        .init("aug", "Augmented", "+", "1 3 #5", .triads),
        .init("5", "Power chord", "5", "1 5", .triads),
        .init("maj7", "Major 7", "maj7", "1 3 5 7", .sevenths),
        .init("7", "Dominant 7", "7", "1 3 5 b7", .sevenths),
        .init("m7", "Minor 7", "m7", "1 b3 5 b7", .sevenths),
        .init("m7b5", "Half-diminished", "m7♭5", "1 b3 b5 b7", .sevenths),
        .init("dim7", "Diminished 7", "°7", "1 b3 b5 bb7", .sevenths),
        .init("mmaj7", "Minor-major 7", "m(maj7)", "1 b3 5 7", .sevenths),
        .init("6", "Major 6", "6", "1 3 5 6", .sevenths),
        .init("m6", "Minor 6", "m6", "1 b3 5 6", .sevenths),
        .init("sus2", "Suspended 2", "sus2", "1 2 5", .suspended),
        .init("sus4", "Suspended 4", "sus4", "1 4 5", .suspended),
        .init("7sus4", "Dominant 7 sus4", "7sus4", "1 4 5 b7", .suspended),
        .init("add9", "Add 9", "add9", "1 3 5 9", .suspended),
        .init("9", "Dominant 9", "9", "1 3 5 b7 9", .extended),
        .init("maj9", "Major 9", "maj9", "1 3 5 7 9", .extended),
        .init("m9", "Minor 9", "m9", "1 b3 5 b7 9", .extended),
        .init("7b9", "Dominant 7♭9", "7♭9", "1 3 5 b7 b9", .extended),
        .init("7#9", "Dominant 7♯9", "7♯9", "1 3 5 b7 #9", .extended),
        .init("11", "Minor 11", "m11", "1 b3 5 b7 9 11", .extended),
        .init("13", "Dominant 13", "13", "1 3 5 b7 9 13", .extended),
    ]

    /// Tones a voicing cannot leave out (the fifth and the ninth under an 11 or 13 can go).
    var essential: Set<Int> {
        var keep = Set(formula.map { $0.semitones % 12 })
        if formula.count >= 4, let fifth = formula.first(where: { $0.degree == 5 && $0.semitones == 7 }) { keep.remove(fifth.semitones % 12) }
        if formula.count >= 6 { formula.filter { $0.degree == 9 }.forEach { keep.remove($0.semitones % 12) } }
        return keep
    }
}

struct ScaleKind: Identifiable, Hashable {
    let id: String
    let name: String
    let formula: [Degree]
    let family: Family
    /// One line on its sound and where it is used.
    let blurb: String
    enum Family: String, CaseIterable { case common = "Essentials", pentatonic = "Pentatonic & blues", minor = "Minor colours", symmetric = "Symmetric", world = "World" }

    init(_ id: String, _ name: String, _ spec: String, _ family: Family, _ blurb: String) {
        self.id = id; self.name = name; self.formula = degrees(spec); self.family = family; self.blurb = blurb
    }

    static let all: [ScaleKind] = [
        .init("major", "Major", "1 2 3 4 5 6 7", .common, "The reference: bright and resolved. Every mode comes from it."),
        .init("minor", "Natural minor", "1 2 b3 4 5 b6 b7", .common, "Aeolian. Sad, open, the backbone of rock and pop ballads."),
        .init("harmonic", "Harmonic minor", "1 2 b3 4 5 b6 7", .minor, "The raised 7th pulls hard to the root: neoclassical, flamenco."),
        .init("melodic", "Melodic minor", "1 2 b3 4 5 6 7", .minor, "Jazz minor: a minor 3rd on a major scale. Source of the altered scale."),
        .init("majpent", "Major pentatonic", "1 2 3 5 6", .pentatonic, "Five notes, no half steps: country, pop, sweet melodies."),
        .init("minpent", "Minor pentatonic", "1 b3 4 5 b7", .pentatonic, "The first scale most guitarists learn. Rock and blues licks."),
        .init("blues", "Blues", "1 b3 4 b5 5 b7", .pentatonic, "Minor pentatonic with the ♭5 blue note."),
        .init("majblues", "Major blues", "1 2 b3 3 5 6", .pentatonic, "Major pentatonic with the ♭3 that slides into the 3rd."),
        .init("whole", "Whole tone", "1 2 3 #4 #5 b7", .symmetric, "Six whole steps: dreamy, floating, over augmented chords."),
        .init("hw", "Diminished (half-whole)", "1 b2 #2 3 #4 5 6 b7", .symmetric, "Over dominant 7♭9 chords. Repeats every minor 3rd."),
        .init("wh", "Diminished (whole-half)", "1 2 b3 4 b5 b6 6 7", .symmetric, "Over diminished 7 chords."),
        .init("phrygdom", "Phrygian dominant", "1 b2 3 4 5 b6 b7", .world, "5th mode of harmonic minor: Spanish, Middle Eastern, metal."),
        .init("hungarian", "Hungarian minor", "1 2 b3 #4 5 b6 7", .world, "Two augmented 2nds: dark and exotic."),
        .init("insen", "In-sen", "1 b2 4 5 b7", .world, "Japanese pentatonic: sparse and haunting."),
        .init("hirajoshi", "Hirajōshi", "1 2 b3 5 b6", .world, "Japanese pentatonic with a minor colour."),
    ]
}

struct Mode: Identifiable, Hashable {
    let id: String
    let name: String
    let formula: [Degree]
    /// The note that makes it sound like itself, compared with major or minor.
    let character: Int
    let chord: String
    let mood: String
    /// Brightest (+3) to darkest (−3).
    let brightness: Int

    init(_ name: String, _ spec: String, character: Int, chord: String, mood: String, brightness: Int) {
        self.id = name; self.name = name; self.formula = degrees(spec); self.character = character
        self.chord = chord; self.mood = mood; self.brightness = brightness
    }

    static let major: [Mode] = [
        .init("Lydian", "1 2 3 #4 5 6 7", character: 6, chord: "maj7♯11", mood: "Brightest. Floating, cinematic: the ♯4 lifts it.", brightness: 3),
        .init("Ionian", "1 2 3 4 5 6 7", character: 4, chord: "maj7", mood: "The major scale: resolved, happy, home.", brightness: 2),
        .init("Mixolydian", "1 2 3 4 5 6 b7", character: 10, chord: "7", mood: "Major with a ♭7: bluesy, rock, funk grooves.", brightness: 1),
        .init("Dorian", "1 2 b3 4 5 6 b7", character: 9, chord: "m7 (♮6)", mood: "Minor with a bright 6th: soulful, jazzy, Santana.", brightness: 0),
        .init("Aeolian", "1 2 b3 4 5 b6 b7", character: 8, chord: "m7", mood: "The natural minor: sad, epic, ballads.", brightness: -1),
        .init("Phrygian", "1 b2 b3 4 5 b6 b7", character: 1, chord: "m7 (♭9)", mood: "The ♭2 gives it a Spanish, dark, metal edge.", brightness: -2),
        .init("Locrian", "1 b2 b3 4 b5 b6 b7", character: 6, chord: "m7♭5", mood: "Darkest. Unstable ♭5: tension, used sparingly.", brightness: -3),
    ]
}

// MARK: - Voicings

/// A chord shape on the neck: a fret per string (lowest first), nil = muted, 0 = open.
struct Voicing: Hashable {
    let frets: [Int?]
    /// The lowest fretted position, for the diagram's window.
    var base: Int { frets.compactMap { $0 }.filter { $0 > 0 }.min() ?? 1 }
    var span: Int { let f = frets.compactMap { $0 }.filter { $0 > 0 }; return (f.max() ?? 0) - (f.min() ?? 0) }
    /// A barre: the lowest fret held by a finger across two strings or more, when needed.
    var barre: (fret: Int, from: Int, to: Int)? {
        let b = base
        let at = frets.indices.filter { frets[$0] == b }
        guard at.count >= 2, b > 0, let lo = at.first, let hi = at.last else { return nil }
        // Every string between must be at or above the barre fret.
        guard (lo...hi).allSatisfy({ (frets[$0] ?? -1) >= b }) else { return nil }
        return (b, lo, hi)
    }
}

enum VoicingFinder {
    /// Playable shapes for `root` + `quality` on `tuning` (MIDI, lowest string first), easiest first.
    /// A shape spans at most 4 frets, needs at most 4 fingers (a barre counts as one), has the root in
    /// the bass, every essential tone, and mutes only strings at the bottom (or one inside, on 6+ strings).
    @MainActor private static var cache: [String: [Voicing]] = [:]

    /// Cached: the page asks again on every redraw.
    @MainActor static func cached(root: Int, quality: ChordQuality, tuning: [Int]) -> [Voicing] {
        let key = "\(root)|\(quality.id)|\(tuning)"
        if let v = cache[key] { return v }
        if cache.count > 400 { cache.removeAll() }
        let v = voicings(root: root, quality: quality, tuning: tuning)
        cache[key] = v
        return v
    }

    static func voicings(root: Int, quality: ChordQuality, tuning: [Int], maxFret: Int = 15, limit: Int = 6) -> [Voicing] {
        let tones = Set(quality.formula.map { ($0.semitones + root) % 12 })
        let essential = Set(quality.essential.map { ($0 + root) % 12 })
        let n = tuning.count
        var found: [(Voicing, Double)] = []
        var seen = Set<[Int?]>()
        for start in 0...maxFret {
            let window = start == 0 ? Array(0...4) : Array(start...(start + 3))
            // Per string: muted, or a fret in the window (open allowed) whose note is a chord tone.
            let options: [[Int?]] = tuning.map { open in
                var o: [Int?] = [nil]
                for f in Set(window + [0]).sorted() where (open + f) % 12 >= 0 && tones.contains((open + f) % 12) {
                    o.append(f)
                }
                return o
            }
            var pick = [Int?](repeating: nil, count: n)
            func walk(_ s: Int) {
                if s == n {
                    evaluate(pick)
                    return
                }
                for f in options[s] {
                    pick[s] = f
                    walk(s + 1)
                }
            }
            func evaluate(_ frets: [Int?]) {
                let played = frets.indices.filter { frets[$0] != nil }
                guard played.count >= min(3, quality.formula.count), let low = played.first else { return }
                // Root in the bass.
                guard (tuning[low] + frets[low]!) % 12 == root else { return }
                // Mutes: only below the bass, plus at most one inside on six strings or more.
                let inside = (low...played.last!).filter { frets[$0] == nil }.count
                guard inside == 0 || (inside == 1 && n >= 6 && quality.formula.count >= 4) else { return }
                let pcs = Set(played.map { (tuning[$0] + frets[$0]!) % 12 })
                guard essential.isSubset(of: pcs) else { return }
                let fretted = played.compactMap { frets[$0] }.filter { $0 > 0 }
                if let lo = fretted.min(), let hi = fretted.max(), hi - lo > 3 { return }
                let v = Voicing(frets: frets)
                // Fingers: a barre covers every string at the lowest fret.
                let lowest = fretted.min() ?? 0
                let atLowest = fretted.filter { $0 == lowest }.count
                let fingers = v.barre != nil ? fretted.count - atLowest + 1 : fretted.count
                guard fingers <= 4 else { return }
                guard seen.insert(frets).inserted else { return }
                let muted = n - played.count
                let missing = tones.subtracting(pcs).count
                let score = Double(lowest) * 0.6 + Double(muted) * 1.2 + Double(missing) * 0.8 + Double(fingers) * 0.3
                    - Double(played.count) * 0.4 + (inside > 0 ? 1.5 : 0)
                found.append((v, score))
            }
            walk(0)
        }
        // Easiest first, then keep shapes spread along the neck.
        let sorted = found.sorted { $0.1 < $1.1 }.map { $0.0 }
        var out: [Voicing] = []
        for v in sorted where out.count < limit {
            if out.contains(where: { abs($0.base - v.base) <= 1 && $0.frets.compactMap { $0 }.count == v.frets.compactMap { $0 }.count }) { continue }
            out.append(v)
        }
        return out.sorted { $0.base < $1.base }
    }
}
