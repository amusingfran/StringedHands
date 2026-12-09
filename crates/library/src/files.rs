//! The plain-text formats of the library folders. The files are the source of truth; the index
//! (see `lib.rs`) is rebuilt from them.
//!
//! - `Routines/<name>.md`: a numbered list of blocks,
//!   `1. Spider exercise · 15 min · [[Methods/Speed.pdf#p=34]] · 100 bpm · bars 13-16 · note`.
//! - `Videos/<name>.md`: frontmatter `url`, `title`, `channel`, `thumbnail`, `tags`, then a
//!   `## Segments` list: `- Solo bars 1-8 · 01:14.2–01:48.0 · 75%`.
//! - `Playlists/<name>.md`: a list of `[[Videos/x.md]]` links (or bare URLs).
//! - `Methods/<book>.exercises.md`: `- p. 34 · Spider exercise · 120 bpm · crop 20–45%`.
//! - `Tags.md`: `- Tabs/x.gpx: metal, solo` for files that cannot carry frontmatter.

use std::fs;
use std::io;
use std::path::Path;

/// Frontmatter as ordered key/value pairs (a small YAML subset: `key: value` and `key: [a, b]`).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Front {
    pub pairs: Vec<(String, String)>,
}

impl Front {
    pub fn get(&self, k: &str) -> Option<&str> {
        self.pairs.iter().find(|(key, _)| key == k).map(|(_, v)| v.as_str()).filter(|v| !v.is_empty())
    }

    pub fn list(&self, k: &str) -> Vec<String> {
        let Some(v) = self.get(k) else { return vec![] };
        let v = v.trim().trim_start_matches('[').trim_end_matches(']');
        v.split(',').map(|s| unquote(s.trim()).to_string()).filter(|s| !s.is_empty()).collect()
    }

    pub fn set(&mut self, k: &str, v: String) {
        match self.pairs.iter_mut().find(|(key, _)| key == k) {
            Some(p) => p.1 = v,
            None => self.pairs.push((k.into(), v)),
        }
    }

    pub fn render(&self) -> String {
        let mut s = String::from("---\n");
        for (k, v) in &self.pairs {
            s.push_str(&format!("{k}: {v}\n"));
        }
        s.push_str("---\n");
        s
    }
}

fn unquote(s: &str) -> &str {
    let s = s.trim();
    if s.len() >= 2 && ((s.starts_with('"') && s.ends_with('"')) || (s.starts_with('\'') && s.ends_with('\''))) {
        &s[1..s.len() - 1]
    } else {
        s
    }
}

/// Split a Markdown file into its frontmatter and body.
pub fn split(text: &str) -> (Front, &str) {
    let Some(rest) = text.strip_prefix("---\n") else { return (Front::default(), text) };
    let Some(end) = rest.find("\n---\n").map(|e| e + 1).or_else(|| rest.strip_suffix("---").map(|r| r.len())) else {
        return (Front::default(), text);
    };
    let mut f = Front::default();
    for line in rest[..end].lines() {
        if let Some((k, v)) = line.split_once(':') {
            let k = k.trim();
            if !k.is_empty() && !k.starts_with('#') {
                f.pairs.push((k.to_string(), unquote(v).to_string()));
            }
        }
    }
    let body_start = 4 + end + 4;
    (f, text.get(body_start..).unwrap_or(""))
}

pub fn list_value(items: &[String]) -> String { format!("[{}]", items.join(", ")) }

/// One line of text: our separators and line breaks would break the formats.
pub fn clean(s: &str) -> String { s.replace(['\n', '\r'], " ").replace(" · ", ", ").trim().to_string() }

pub fn write_atomic(path: &Path, text: &str) -> io::Result<()> {
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir)?;
    }
    let tmp = path.with_extension("tmp~");
    fs::write(&tmp, text)?;
    fs::rename(&tmp, path)
}

pub fn read(path: &Path) -> io::Result<String> {
    match fs::read_to_string(path) {
        Ok(s) => Ok(s),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(String::new()),
        Err(e) => Err(e),
    }
}

// MARK: Links

/// `[[Methods/Speed.pdf#p=34]]` → ("Methods/Speed.pdf", Some("p=34")).
pub fn link(s: &str) -> Option<(String, Option<String>)> {
    let inner = s.trim().strip_prefix("[[")?.strip_suffix("]]")?;
    let inner = inner.split('|').next().unwrap_or(inner);
    Some(match inner.split_once('#') {
        Some((p, f)) => (p.trim().to_string(), Some(f.trim().to_string()).filter(|f| !f.is_empty())),
        None => (inner.trim().to_string(), None),
    })
}

// MARK: Routines

#[derive(Debug, Clone, PartialEq)]
pub struct RoutineBlock {
    pub title: String,
    pub minutes: f64,
    /// Path relative to the data folder (or a URL).
    pub resource: Option<String>,
    /// What inside the resource: `p=34`, a segment name, `t=74.2-108`.
    pub anchor: Option<String>,
    pub bpm: Option<u32>,
    pub bars: Option<(u32, u32)>,
    pub note: Option<String>,
    /// A second link on the same line (METHOD §2.3): the block opens both side by side. The method
    /// (PDF/EPUB) is always `resource` and the tab the companion, whatever order the line uses.
    pub companion: Option<String>,
    pub companion_anchor: Option<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Routine {
    pub title: String,
    pub tags: Vec<String>,
    pub blocks: Vec<RoutineBlock>,
    /// Lines that look like blocks but could not be read (shown to the user, never dropped silently).
    pub problems: Vec<String>,
}

/// "10 min", "1 h", "1 h 30 min", "1h30", "90m".
pub fn parse_duration(s: &str) -> Option<f64> {
    let s = s.trim().to_lowercase().replace(' ', "");
    let mut total = 0.0;
    let mut num = String::new();
    let mut any = false;
    let mut chars = s.chars().peekable();
    while let Some(c) = chars.next() {
        if c.is_ascii_digit() || c == '.' || c == ',' {
            num.push(if c == ',' { '.' } else { c });
            continue;
        }
        let n: f64 = num.parse().ok()?;
        num.clear();
        match c {
            'h' => total += n * 60.0,
            'm' => total += n,
            's' => total += n / 60.0,
            _ => return None,
        }
        any = true;
        // skip the rest of the unit word ("min", "hr", "sec")
        while chars.peek().is_some_and(|c| c.is_alphabetic()) {
            chars.next();
        }
    }
    if !num.is_empty() {
        return None;
    }
    if any && total > 0.0 { Some(total) } else { None }
}

pub fn parse_routine(name: &str, text: &str) -> Routine {
    let (front, body) = split(text);
    let mut title = front.get("title").map(String::from);
    let mut blocks = Vec::new();
    let mut problems = Vec::new();
    for line in body.lines() {
        let l = line.trim();
        if title.is_none()
            && let Some(h) = l.strip_prefix("# ") {
                title = Some(h.trim().to_string());
                continue;
            }
        // "1. …", "1) …" or "- …"
        let item = if let Some(r) = l.strip_prefix("- ").or_else(|| l.strip_prefix("* ")) {
            r
        } else {
            let digits = l.chars().take_while(|c| c.is_ascii_digit()).count();
            if digits == 0 {
                continue;
            }
            match l[digits..].strip_prefix(". ").or_else(|| l[digits..].strip_prefix(") ")) {
                Some(r) => r,
                None => continue,
            }
        };
        match parse_block(item) {
            Some(b) => blocks.push(b),
            None => problems.push(l.to_string()),
        }
    }
    Routine { title: title.unwrap_or_else(|| name.to_string()), tags: front.list("tags"), blocks, problems }
}

fn parse_block(item: &str) -> Option<RoutineBlock> {
    let parts: Vec<&str> = item.split(" · ").map(str::trim).collect();
    let mut b = RoutineBlock { title: String::new(), minutes: 0.0, resource: None, anchor: None, bpm: None, bars: None, note: None, companion: None, companion_anchor: None };
    let mut notes = Vec::new();
    for (i, p) in parts.iter().enumerate() {
        if let Some((path, anchor)) = link(p) {
            if b.title.is_empty() && i == 0 {
                b.title = Path::new(&path).file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
            }
            if b.resource.is_some() && b.companion.is_none() {
                b.companion = Some(path);
                b.companion_anchor = anchor;
            } else {
                b.resource = Some(path);
                b.anchor = anchor;
            }
        } else if p.starts_with("http://") || p.starts_with("https://") {
            b.resource = Some(p.to_string());
        } else if let Some(n) = p.strip_suffix("bpm").and_then(|n| n.trim().parse().ok()) {
            b.bpm = Some(n);
        } else if let Some(r) = p.strip_prefix("bars ").or_else(|| p.strip_prefix("bar ")) {
            let (a, z) = r.split_once(['-', '–']).unwrap_or((r, r));
            b.bars = Some((a.trim().parse().ok()?, z.trim().parse().ok()?));
        } else if b.minutes == 0.0 && let Some(m) = parse_duration(p) {
            b.minutes = m;
        } else if i == 0 {
            b.title = p.to_string();
        } else if !p.is_empty() {
            notes.push(*p);
        }
    }
    if b.title.is_empty() || b.minutes <= 0.0 {
        return None;
    }
    let is_tab = |p: &str| Path::new(p).extension().is_some_and(|e| crate::TAB_EXT.contains(&e.to_string_lossy().to_lowercase().as_str()));
    if let (Some(r), Some(c)) = (&b.resource, &b.companion) {
        if is_tab(r) && !is_tab(c) {
            std::mem::swap(&mut b.resource, &mut b.companion);
            std::mem::swap(&mut b.anchor, &mut b.companion_anchor);
        }
    }
    if !notes.is_empty() {
        b.note = Some(notes.join(" · "));
    }
    Some(b)
}

// MARK: Videos

#[derive(Debug, Clone, PartialEq)]
pub struct Segment {
    pub name: String,
    pub start: f64,
    pub end: f64,
    /// Practice speed, 0.25…2.0.
    pub speed: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Video {
    pub url: String,
    pub title: String,
    pub channel: Option<String>,
    pub thumbnail: Option<String>,
    pub tags: Vec<String>,
    pub segments: Vec<Segment>,
    pub notes: String,
}

/// "01:14.2" → 74.2; "1:02:03" → 3723; "74.2" → 74.2.
pub fn parse_time(s: &str) -> Option<f64> {
    let mut total = 0.0;
    for p in s.trim().split(':') {
        total = total * 60.0 + p.trim().parse::<f64>().ok()?;
    }
    Some(total)
}

pub fn format_time(t: f64) -> String {
    let t = t.max(0.0);
    let m = (t / 60.0).floor();
    let s = t - m * 60.0;
    if m >= 60.0 {
        format!("{}:{:02}:{:04.1}", (m / 60.0).floor(), (m % 60.0) as u32, s)
    } else {
        format!("{:02}:{:04.1}", m as u32, s)
    }
}

pub fn segment_line(s: &Segment) -> String {
    format!("- {} · {}–{} · {}%", clean(&s.name), format_time(s.start), format_time(s.end), (s.speed * 100.0).round() as u32)
}

pub fn parse_video(text: &str) -> Option<Video> {
    let (front, body) = split(text);
    let url = front.get("url")?.to_string();
    let mut segments = Vec::new();
    let mut notes = Vec::new();
    let mut in_segments = false;
    for line in body.lines() {
        let l = line.trim();
        if l.starts_with('#') {
            in_segments = l.trim_start_matches('#').trim().eq_ignore_ascii_case("segments");
            continue;
        }
        if in_segments && let Some(item) = l.strip_prefix("- ") {
            let parts: Vec<&str> = item.split(" · ").map(str::trim).collect();
            let range = parts.iter().find_map(|p| {
                let (a, b) = p.split_once(['–', '-'])?;
                Some((parse_time(a)?, parse_time(b)?))
            });
            if let Some((start, end)) = range.filter(|(a, b)| b > a) {
                let speed = parts.iter().find_map(|p| p.strip_suffix('%')?.trim().parse::<f64>().ok()).map(|p| p / 100.0).unwrap_or(1.0);
                segments.push(Segment { name: parts[0].to_string(), start, end, speed: speed.clamp(0.25, 2.0) });
                continue;
            }
        }
        if !in_segments && !l.is_empty() {
            notes.push(l);
        }
    }
    Some(Video {
        title: front.get("title").unwrap_or(&url).to_string(),
        channel: front.get("channel").map(String::from),
        thumbnail: front.get("thumbnail").map(String::from),
        tags: front.list("tags"),
        url,
        segments,
        notes: notes.join("\n"),
    })
}

pub fn render_video(v: &Video) -> String {
    let mut f = Front::default();
    f.set("url", v.url.clone());
    f.set("title", clean(&v.title));
    if let Some(c) = &v.channel {
        f.set("channel", clean(c));
    }
    if let Some(t) = &v.thumbnail {
        f.set("thumbnail", t.clone());
    }
    f.set("tags", list_value(&v.tags));
    let mut s = f.render();
    s.push_str(&format!("# {}\n\n", clean(&v.title)));
    if !v.notes.is_empty() {
        s.push_str(&v.notes);
        s.push_str("\n\n");
    }
    s.push_str("## Segments\n\n");
    for seg in &v.segments {
        s.push_str(&segment_line(seg));
        s.push('\n');
    }
    s
}

/// YouTube video id from the usual URL shapes.
pub fn youtube_id(url: &str) -> Option<String> {
    let u = url.trim();
    let after = |key: &str| u.split_once(key).map(|(_, r)| r.chars().take_while(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_').collect::<String>());
    let id = if u.contains("youtu.be/") {
        after("youtu.be/")
    } else if u.contains("/shorts/") {
        after("/shorts/")
    } else if u.contains("/embed/") {
        after("/embed/")
    } else {
        after("v=")
    }?;
    (id.len() == 11).then_some(id)
}

// MARK: Playlists

pub fn parse_playlist(text: &str) -> (String, Vec<String>) {
    let (front, body) = split(text);
    let mut title = front.get("title").map(String::from);
    let mut items = Vec::new();
    for line in body.lines() {
        let l = line.trim();
        if title.is_none() && let Some(h) = l.strip_prefix("# ") {
            title = Some(h.trim().into());
            continue;
        }
        let item = l.strip_prefix("- ").or_else(|| l.strip_prefix("* ")).unwrap_or_else(|| {
            let d = l.chars().take_while(|c| c.is_ascii_digit()).count();
            if d > 0 { l[d..].strip_prefix(". ").unwrap_or("") } else { "" }
        });
        let first = item.split(" · ").next().unwrap_or("").trim();
        if let Some((p, _)) = link(first) {
            items.push(p);
        } else if first.starts_with("http") {
            items.push(first.to_string());
        }
    }
    (title.unwrap_or_default(), items)
}

// MARK: Exercises

#[derive(Debug, Clone, PartialEq)]
pub struct Exercise {
    pub page: u32,
    pub name: String,
    pub bpm: Option<u32>,
    /// Vertical crop of the page, 0…1 from the top.
    pub crop: Option<(f64, f64)>,
}

pub fn exercise_line(e: &Exercise) -> String {
    let mut s = format!("- p. {} · {}", e.page, clean(&e.name));
    if let Some(b) = e.bpm {
        s.push_str(&format!(" · {b} bpm"));
    }
    if let Some((a, b)) = e.crop {
        s.push_str(&format!(" · crop {}–{}%", (a * 100.0).round() as u32, (b * 100.0).round() as u32));
    }
    s
}

pub fn parse_exercises(text: &str) -> Vec<Exercise> {
    let (_, body) = split(text);
    body.lines()
        .filter_map(|l| {
            let item = l.trim().strip_prefix("- ")?;
            let parts: Vec<&str> = item.split(" · ").map(str::trim).collect();
            let page = parts.first()?.strip_prefix("p.")?.trim().parse().ok()?;
            let mut e = Exercise { page, name: parts.get(1).unwrap_or(&"").to_string(), bpm: None, crop: None };
            for p in &parts[1..] {
                if let Some(b) = p.strip_suffix("bpm").and_then(|b| b.trim().parse().ok()) {
                    e.bpm = Some(b);
                } else if let Some(c) = p.strip_prefix("crop ").and_then(|c| c.strip_suffix('%'))
                    && let Some((a, b)) = c.split_once(['–', '-'])
                        && let (Ok(a), Ok(b)) = (a.trim().parse::<f64>(), b.trim().parse::<f64>()) {
                            e.crop = Some((a / 100.0, b / 100.0));
                        }
            }
            Some(e)
        })
        .collect()
}

/// `Methods/Book.pdf` → `Methods/Book.exercises.md`.
pub fn exercises_path(method: &str) -> String {
    let p = Path::new(method);
    let stem = p.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
    // A book outside the data folder (Calibre) is never written next to: its marks live in Methods/Calibre.
    if p.is_absolute() {
        return format!("Methods/Calibre/{stem}.exercises.md");
    }
    match p.parent().map(|d| d.to_string_lossy().into_owned()).filter(|d| !d.is_empty()) {
        Some(d) => format!("{d}/{stem}.exercises.md"),
        None => format!("{stem}.exercises.md"),
    }
}

// MARK: Tags.md

pub fn parse_tags_file(text: &str) -> Vec<(String, Vec<String>)> {
    let (_, body) = split(text);
    body.lines()
        .filter_map(|l| {
            let item = l.trim().strip_prefix("- ")?;
            let (path, tags) = item.rsplit_once(": ")?;
            let tags: Vec<String> = tags.split(',').map(|t| t.trim().to_string()).filter(|t| !t.is_empty()).collect();
            Some((path.trim().to_string(), tags))
        })
        .collect()
}

pub fn render_tags_file(rows: &[(String, Vec<String>)]) -> String {
    let mut s = String::from("---\ntype: tags\n---\n# Tags\n\n");
    for (p, t) in rows.iter().filter(|(_, t)| !t.is_empty()) {
        s.push_str(&format!("- {p}: {}\n", t.join(", ")));
    }
    s
}

pub fn normalize_tag(t: &str) -> String {
    t.trim().trim_start_matches('#').split_whitespace().collect::<Vec<_>>().join("-").to_lowercase().replace([',', '[', ']', ':'], "")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn routine_blocks() {
        let r = parse_routine(
            "daily",
            "---\ntitle: Daily technique\ntags: [technique, speed]\n---\n# ignored\n\n1. Warm-up · 10 min\n2. Spider · 15 min · [[Methods/Speed.pdf#p=34]] · 100 bpm\n3. [[Tabs/Drift.gpx]] · 1 h 5 min · bars 13-16 · 90 bpm · slow first\n- Video · 10 min · [[Videos/Sweep.md#Solo bars 1-8]]\n4. Broken line without time\nText that is not a block.\n",
        );
        assert_eq!(r.title, "Daily technique");
        assert_eq!(r.tags, ["technique", "speed"]);
        assert_eq!(r.blocks.len(), 4);
        assert_eq!(r.blocks[0].minutes, 10.0);
        assert_eq!(r.blocks[1].resource.as_deref(), Some("Methods/Speed.pdf"));
        assert_eq!(r.blocks[1].anchor.as_deref(), Some("p=34"));
        assert_eq!(r.blocks[1].bpm, Some(100));
        assert_eq!(r.blocks[2].title, "Drift");
        assert_eq!(r.blocks[2].minutes, 65.0);
        assert_eq!(r.blocks[2].bars, Some((13, 16)));
        assert_eq!(r.blocks[2].note.as_deref(), Some("slow first"));
        assert_eq!(r.blocks[3].anchor.as_deref(), Some("Solo bars 1-8"));
        assert_eq!(r.problems, ["4. Broken line without time"]);
    }

    /// METHOD §2.3: a method and a tab on one line open side by side; the method is always the main one.
    #[test]
    fn method_and_tab_blocks() {
        let r = parse_routine("l2", "1. Mixed-escape matrix (E Dorian) · 15 min · [[Methods/Guides/Virtuoso-Method-Level-2.pdf#p=4]] · [[Tabs/Exercises/L2-01-mixed-escape-dorian.ly]] · 100 bpm · bars 1-3 · Speed bursts on pattern A\n2. Reverse · 5 min · [[Tabs/Exercises/L2-01-mixed-escape-dorian.ly]] · [[Methods/Guides/Virtuoso-Method-Level-2.pdf#p=6]]\n");
        let b = &r.blocks[0];
        assert_eq!((b.title.as_str(), b.minutes, b.bpm, b.bars), ("Mixed-escape matrix (E Dorian)", 15.0, Some(100), Some((1, 3))));
        assert_eq!((b.resource.as_deref(), b.anchor.as_deref()), (Some("Methods/Guides/Virtuoso-Method-Level-2.pdf"), Some("p=4")));
        assert_eq!(b.companion.as_deref(), Some("Tabs/Exercises/L2-01-mixed-escape-dorian.ly"));
        assert_eq!(b.note.as_deref(), Some("Speed bursts on pattern A"));
        let b = &r.blocks[1];
        assert_eq!((b.resource.as_deref(), b.anchor.as_deref()), (Some("Methods/Guides/Virtuoso-Method-Level-2.pdf"), Some("p=6")));
        assert_eq!(b.companion.as_deref(), Some("Tabs/Exercises/L2-01-mixed-escape-dorian.ly"));
    }

    #[test]
    fn durations() {
        assert_eq!(parse_duration("10 min"), Some(10.0));
        assert_eq!(parse_duration("1h30"), None, "a bare number after a unit is ambiguous");
        assert_eq!(parse_duration("1 h 30 min"), Some(90.0));
        assert_eq!(parse_duration("90m"), Some(90.0));
        assert_eq!(parse_duration("2 h"), Some(120.0));
        assert_eq!(parse_duration("100 bpm"), None);
        assert_eq!(parse_duration("slow"), None);
    }

    #[test]
    fn video_round_trip() {
        let v = Video {
            url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ".into(),
            title: "Sweep lesson".into(),
            channel: Some("Some Channel".into()),
            thumbnail: Some("https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg".into()),
            tags: vec!["sweep".into()],
            segments: vec![Segment { name: "Solo bars 1-8".into(), start: 74.2, end: 108.0, speed: 0.75 }],
            notes: "Watch the right hand.".into(),
        };
        let text = render_video(&v);
        assert!(text.contains("- Solo bars 1-8 · 01:14.2–01:48.0 · 75%"));
        assert_eq!(parse_video(&text), Some(v));
        assert_eq!(youtube_id("https://youtu.be/dQw4w9WgXcQ?t=3"), Some("dQw4w9WgXcQ".into()));
        assert_eq!(youtube_id("https://www.youtube.com/watch?list=x&v=dQw4w9WgXcQ"), Some("dQw4w9WgXcQ".into()));
        assert_eq!(youtube_id("https://example.com"), None);
        assert_eq!(parse_time("1:02:03"), Some(3723.0));
    }

    #[test]
    fn exercises_and_tags() {
        let e = Exercise { page: 34, name: "Spider".into(), bpm: Some(120), crop: Some((0.2, 0.45)) };
        assert_eq!(exercise_line(&e), "- p. 34 · Spider · 120 bpm · crop 20–45%");
        assert_eq!(parse_exercises(&format!("# x\n{}\n- nonsense\n", exercise_line(&e))), vec![e]);
        assert_eq!(exercises_path("Methods/Speed Mechanics.pdf"), "Methods/Speed Mechanics.exercises.md");
        let rows = vec![("Tabs/a: b.gpx".to_string(), vec!["metal".to_string(), "solo".to_string()])];
        assert_eq!(parse_tags_file(&render_tags_file(&rows)), rows);
        assert_eq!(normalize_tag(" #Alternate Picking "), "alternate-picking");
    }

    #[test]
    fn playlists() {
        let (t, items) = parse_playlist("# Sweeps\n\n1. [[Videos/A.md]] · first\n- https://youtu.be/dQw4w9WgXcQ\n- plain text\n");
        assert_eq!(t, "Sweeps");
        assert_eq!(items, ["Videos/A.md", "https://youtu.be/dQw4w9WgXcQ"]);
    }
}
