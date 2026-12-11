//! `Techniques.md`: a map from techniques to the chapters and pages that teach them.
//!
//! ```text
//! ## Sweep picking
//! - [[Methods/Speed Mechanics.pdf#p=49|Speed Mechanics › Sweep Picking]]
//! ```
//!
//! Every `## heading` becomes a tag (`#sweep-picking`) on the linked chapter, exercise or book. The
//! file is the user's: Stringed Hands drafts it once from the books' contents (keyword matching on
//! chapter titles) and never rewrites it.

use crate::files;

pub const FILE: &str = "Techniques.md";

/// (technique, keywords). Keywords are matched against lower-cased, accent-folded chapter titles.
pub const VOCABULARY: &[(&str, &[&str])] = &[
    ("Alternate picking", &["alternate picking", "alternate-picking", "pua alterna", "tremolo picking"]),
    ("Economy picking", &["economy picking", "economy"]),
    ("Sweep picking", &["sweep"]),
    ("Legato", &["legato", "hammer-on", "hammer on", "hammeron", "pull-off", "pull off", "pulloff", "ligado"]),
    ("Tapping", &["tapping"]),
    ("Bends and vibrato", &["bend", "vibrato"]),
    ("String skipping", &["string skip", "skipping"]),
    ("Arpeggios", &["arpeggio", "arpegio", "triad"]),
    ("Pentatonic and blues", &["pentatonic", "pentatonica", "blues scale"]),
    ("Scales and modes", &["scale", "escala", "mode", "modal", "modo"]),
    ("Sequences", &["sequenc", "melodic pattern", "secuencia"]),
    ("Rhythm and timing", &["rhythm", "ritmo", "offbeat", "groove", "timing", "syncopat"]),
    ("Speed and stamina", &["speed", "velocidad", "stamina", "endurance", "burst"]),
    ("Dexterity", &["dexterity", "coordination", "strength", "finger"]),
    ("Chords and harmony", &["chord", "acorde", "harmony", "armonia", "voicing", "substitution"]),
    ("Improvisation", &["improvis", "soloing", "solo "]),
    ("Theory", &["theory", "teoria", "interval", "circle of fifths", "key signature"]),
    ("Reading music", &["reading", "sheet music", "lectura", "notation"]),
    ("Practice planning", &["practic", "practica", "workout", "routine", "rutina"]),
    // METHOD.md §1.3: modern virtuoso and session vocabulary.
    ("Hybrid picking", &["hybrid picking", "hybrid", "chicken pick", "banjo roll", "pua hibrida"]),
    ("Odd meters", &["odd meter", "odd time", "irregular", "polyrhythm", "polymeter", "7/8", "5/8", "compas irregular"]),
    ("Triad pairs", &["triad pair", "triad stack", "upper-structure", "upper structure", "pares de triadas"]),
    ("Compound chords", &["compound chord", "open voicing", "add9", "voice leading", "acordes compuestos"]),
    ("Muting and control", &["muting", "palm mute", "noise", "scratch", "dead note", "silenciamiento"]),
    ("Pick slanting", &["pick slant", "slanting", "escape", "crosspicking", "inside picking", "outside picking"]),
];

/// Links of one technique: (path, anchor) where anchor is `p=N` or None for the whole book.
pub type Links = Vec<(String, Option<String>)>;

/// Parse the map: technique headings and the `[[links]]` under them.
pub fn parse(text: &str) -> Vec<(String, Links)> {
    let (_, body) = files::split(text);
    let mut out: Vec<(String, Links)> = Vec::new();
    for line in body.lines() {
        let l = line.trim();
        if l.starts_with("##") && !l.starts_with("###") {
            out.push((l[2..].trim().to_string(), vec![]));
            continue;
        }
        if l.starts_with("# ") {
            continue;
        }
        let Some((_, links)) = out.last_mut() else { continue };
        let mut rest = l;
        while let Some(i) = rest.find("[[") {
            let Some(j) = rest[i..].find("]]") else { break };
            if let Some(link) = files::link(&rest[i..i + j + 2]) {
                links.push(link);
            }
            rest = &rest[i + j + 2..];
        }
    }
    out.retain(|(t, _)| !files::normalize_tag(t).is_empty());
    out
}

pub fn fold(s: &str) -> String {
    s.to_lowercase()
        .chars()
        .map(|c| match c {
            'á' | 'à' | 'ä' | 'â' => 'a',
            'é' | 'è' | 'ë' | 'ê' => 'e',
            'í' | 'ì' | 'ï' | 'î' => 'i',
            'ó' | 'ò' | 'ö' | 'ô' => 'o',
            'ú' | 'ù' | 'ü' | 'û' => 'u',
            'ñ' => 'n',
            '–' | '—' => '-',
            c => c,
        })
        .collect()
}

/// Techniques a chapter title talks about.
pub fn techniques_in(title: &str) -> Vec<&'static str> {
    let t = format!("{} ", fold(title));
    VOCABULARY.iter().filter(|(_, kws)| kws.iter().any(|k| t.contains(k))).map(|(name, _)| *name).collect()
}

/// A chapter of a book, as the index knows it.
pub struct ChapterRef<'a> {
    pub path: &'a str,
    pub book: &'a str,
    pub title: &'a str,
    pub page: u32,
}

/// Draft a map from chapter titles. Books are named by their short title (before any colon).
pub fn draft(chapters: &[ChapterRef]) -> String {
    let mut s = String::from(
        "# Techniques\n\nWhere each technique is taught. Every `## heading` becomes a tag on the chapters linked under it \
         (`## Sweep picking` → #sweep-picking), so ⌘K can list them. Stringed Hands drafted this from the books' contents; \
         edit it freely, it is never rewritten.\n",
    );
    for (name, _) in VOCABULARY {
        let lines: Vec<String> = chapters
            .iter()
            .filter(|c| techniques_in(c.title).contains(name))
            .map(|c| {
                let book = c.book.split(':').next().unwrap_or(c.book).trim();
                let label = format!("{book} › {}", c.title).replace(['[', ']', '|'], " ");
                format!("- [[{}#p={}|{}]]", c.path, c.page, label.split_whitespace().collect::<Vec<_>>().join(" "))
            })
            .collect();
        if !lines.is_empty() {
            s.push_str(&format!("\n## {name}\n\n{}\n", lines.join("\n")));
        }
    }
    s
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keywords_find_techniques() {
        assert_eq!(techniques_in("Sweep Picking"), ["Sweep picking"]);
        assert_eq!(techniques_in("Combining Hammer-Ons and Pull-Offs"), ["Legato"]);
        assert_eq!(techniques_in("Chapter Four - Scale Sequences"), ["Scales and modes", "Sequences"]);
        assert_eq!(techniques_in("Técnica de púa alterna"), ["Alternate picking"]);
        assert!(techniques_in("Introduction").is_empty());
    }

    #[test]
    fn method_vocabulary() {
        assert!(techniques_in("Odd Time Signatures in 7/8").contains(&"Odd meters"));
        assert!(techniques_in("Triad Pairs for Fusion").contains(&"Triad pairs"));
        assert!(techniques_in("Hybrid Picking & Chicken Pickin'").contains(&"Hybrid picking"));
        assert!(techniques_in("Two-way pick slanting").contains(&"Pick slanting"));
        assert!(techniques_in("Palm Muting and Noise Control").contains(&"Muting and control"));
        assert!(techniques_in("Compound Chords and Voice Leading").contains(&"Compound chords"));
    }

    #[test]
    fn draft_then_parse() {
        let ch = [
            ChapterRef { path: "/Books/Speed.pdf", book: "Speed Mechanics for Lead Guitar: A Method", title: "Sweep Picking", page: 49 },
            ChapterRef { path: "Methods/Gym.epub", book: "Finger Gym", title: "Hammer-ons", page: 14 },
            ChapterRef { path: "Methods/Gym.epub", book: "Finger Gym", title: "About the author", page: 60 },
        ];
        let text = draft(&ch);
        assert!(text.contains("## Sweep picking\n\n- [[/Books/Speed.pdf#p=49|Speed Mechanics for Lead Guitar › Sweep Picking]]"));
        let map = parse(&text);
        let names: Vec<&str> = map.iter().map(|(n, _)| n.as_str()).collect();
        assert_eq!(names, ["Sweep picking", "Legato"]);
        assert_eq!(map[1].1, vec![("Methods/Gym.epub".to_string(), Some("p=14".to_string()))]);
    }

    #[test]
    fn parse_whole_books_and_several_links() {
        let map = parse("# Techniques\n\n## Tapping\n- [[Methods/A.pdf]] and [[Methods/B.pdf#p=3|B]]\nloose text\n## \n- [[x]]\n");
        assert_eq!(map.len(), 1);
        assert_eq!(map[0].1, vec![("Methods/A.pdf".into(), None), ("Methods/B.pdf".into(), Some("p=3".into()))]);
    }
}
