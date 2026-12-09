//! The practice journal, as plain Markdown files in the user's data folder (the files are the
//! source of truth; any Markdown editor can open them):
//!
//! - `Journal/YYYY-MM-DD.md`: one file per day, YAML frontmatter + free text. The Hub appends one
//!   line per finished block: `- 21:15 · Drift · 18 min · 104 bpm · clean 4/5 · note`.
//! - `Reminders/pending.md`: a checklist, `- [ ] text · resource · YYYY-MM-DD`.
//! - `Notes/<resource>.md`: free notes per resource.
//!
//! Appends never rewrite what is there; the only in-place edits are the ones the user asks for
//! (saving the day's text, ticking a reminder). Every write goes through a temporary file and a
//! rename, so a crash never leaves half a file.

use std::fs;
use std::io;
use std::path::{Path, PathBuf};

pub const MONTHS: [&str; 12] = [
    "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December",
];

#[derive(Debug, Clone, PartialEq)]
pub struct Entry {
    /// "21:15"
    pub time: String,
    pub resource: String,
    pub minutes: u32,
    pub bpm: Option<u32>,
    /// 1..=5
    pub rating: Option<u8>,
    pub note: Option<String>,
}

impl Entry {
    pub fn line(&self) -> String {
        let mut s = format!("- {} · {} · {} min", self.time, clean(&self.resource), self.minutes);
        if let Some(b) = self.bpm {
            s.push_str(&format!(" · {b} bpm"));
        }
        if let Some(r) = self.rating {
            s.push_str(&format!(" · clean {}/5", r.clamp(1, 5)));
        }
        if let Some(n) = self.note.as_deref().map(clean).filter(|n| !n.is_empty()) {
            s.push_str(&format!(" · {n}"));
        }
        s
    }

    /// Read a line written by `line` (or by hand in the same shape). Unknown lines give `None`.
    pub fn parse(line: &str) -> Option<Entry> {
        let rest = line.trim().strip_prefix("- ")?;
        let parts: Vec<&str> = rest.split(" · ").map(str::trim).collect();
        if parts.len() < 3 {
            return None;
        }
        let time = parts[0];
        if time.len() != 5 || time.as_bytes()[2] != b':' || !time.bytes().enumerate().all(|(i, c)| i == 2 || c.is_ascii_digit()) {
            return None;
        }
        let minutes: u32 = parts[2].strip_suffix(" min")?.trim().parse().ok()?;
        let mut e = Entry { time: time.into(), resource: parts[1].into(), minutes, bpm: None, rating: None, note: None };
        let mut notes = Vec::new();
        for p in &parts[3..] {
            if let Some(b) = p.strip_suffix(" bpm").and_then(|b| b.trim().parse().ok()) {
                e.bpm = Some(b);
            } else if let Some(r) = p.strip_prefix("clean ").or_else(|| p.strip_prefix("limpieza ")).and_then(|r| r.strip_suffix("/5")).and_then(|r| r.parse().ok()) {
                e.rating = Some(r);
            } else {
                notes.push(*p);
            }
        }
        if !notes.is_empty() {
            e.note = Some(notes.join(" · "));
        }
        Some(e)
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Reminder {
    pub text: String,
    pub resource: Option<String>,
    pub date: Option<String>,
    pub done: bool,
    /// Line number in the file (0-based), to tick it.
    pub line: usize,
}

#[derive(Debug, Clone, PartialEq)]
pub struct HistoryRow {
    pub date: String,
    pub minutes: u32,
    pub max_bpm: Option<u32>,
}

/// One line of text: separators and line breaks would break the format.
fn clean(s: &str) -> String { s.replace(['\n', '\r'], " ").replace(" · ", ", ").trim().to_string() }

fn valid_date(d: &str) -> bool {
    let b = d.as_bytes();
    d.len() == 10 && b[4] == b'-' && b[7] == b'-' && b.iter().enumerate().all(|(i, c)| i == 4 || i == 7 || c.is_ascii_digit())
}

/// "2026-12-07" → "December 7, 2026".
pub fn long_date(d: &str) -> String {
    if !valid_date(d) {
        return d.into();
    }
    let (y, m, day) = (&d[0..4], d[5..7].parse::<usize>().unwrap_or(1), d[8..10].parse::<u32>().unwrap_or(1));
    format!("{} {day}, {y}", MONTHS[(m.clamp(1, 12)) - 1])
}

/// File name for a resource: keeps letters (accents included), digits, spaces, `-` and `_`.
pub fn file_name(resource: &str) -> String {
    let s: String = resource
        .chars()
        .map(|c| if c.is_alphanumeric() || c == ' ' || c == '-' || c == '_' { c } else { ' ' })
        .collect();
    let s = s.split_whitespace().collect::<Vec<_>>().join(" ");
    if s.is_empty() { "Untitled".into() } else { s.chars().take(120).collect() }
}

fn write_atomic(path: &Path, text: &str) -> io::Result<()> {
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir)?;
    }
    let tmp = path.with_extension("md.tmp");
    fs::write(&tmp, text)?;
    fs::rename(&tmp, path)
}

fn read(path: &Path) -> io::Result<String> {
    match fs::read_to_string(path) {
        Ok(s) => Ok(s),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(String::new()),
        Err(e) => Err(e),
    }
}

/// Split `---\n…\n---\n` frontmatter from the body.
fn split_front(text: &str) -> (&str, &str) {
    if let Some(rest) = text.strip_prefix("---\n") {
        if let Some(end) = rest.find("\n---\n") {
            let cut = 4 + end + 5;
            return (&text[..cut], &text[cut..]);
        }
    }
    ("", text)
}

pub struct Journal {
    root: PathBuf,
}

impl Journal {
    pub fn new(root: impl Into<PathBuf>) -> Journal { Journal { root: root.into() } }

    pub fn root(&self) -> &Path { &self.root }

    pub fn day_path(&self, date: &str) -> PathBuf { self.root.join("Journal").join(format!("{date}.md")) }
    fn reminders_path(&self) -> PathBuf { self.root.join("Reminders").join("pending.md") }
    pub fn notes_path(&self, resource: &str) -> PathBuf { self.root.join("Notes").join(format!("{}.md", file_name(resource))) }

    fn new_day(date: &str) -> String { format!("---\ndate: {date}\n---\n# Journal · {}\n\n", long_date(date)) }

    /// The day's text without its frontmatter ("" if there is no file yet).
    pub fn day(&self, date: &str) -> io::Result<String> {
        let t = read(&self.day_path(date))?;
        Ok(split_front(&t).1.to_string())
    }

    /// Save the day's text as the user edited it; the frontmatter is kept (or created).
    pub fn save_day(&self, date: &str, body: &str) -> io::Result<()> {
        if !valid_date(date) {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "invalid date"));
        }
        let path = self.day_path(date);
        let old = read(&path)?;
        let front = match split_front(&old).0 {
            "" => format!("---\ndate: {date}\n---\n"),
            f => f.to_string(),
        };
        write_atomic(&path, &format!("{front}{body}"))?;
        self.harvest(date, body)?;
        Ok(())
    }

    /// Add a block's line at the end of the day (creating the file with its header).
    pub fn append(&self, date: &str, e: &Entry) -> io::Result<()> {
        if !valid_date(date) {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "invalid date"));
        }
        let path = self.day_path(date);
        let mut t = read(&path)?;
        if t.is_empty() {
            t = Journal::new_day(date);
        }
        if !t.ends_with('\n') {
            t.push('\n');
        }
        t.push_str(&e.line());
        t.push('\n');
        write_atomic(&path, &t)
    }

    /// Every "Next time: …" line (or the Spanish "Próxima vez: …") in `body` becomes a pending reminder (once).
    pub fn harvest(&self, date: &str, body: &str) -> io::Result<usize> {
        let mut n = 0;
        for line in body.lines() {
            let l = line.trim().trim_start_matches(['-', '*', ' ']);
            let lower = l.to_lowercase();
            for key in ["next time:", "próxima vez:", "proxima vez:"] {
                if lower.starts_with(key) {
                    let text: String = l.chars().skip(key.chars().count()).collect();
                    let text = text.trim();
                    if !text.is_empty() && self.add_reminder(text, None, Some(date))? {
                        n += 1;
                    }
                }
            }
        }
        Ok(n)
    }

    pub fn reminders(&self) -> io::Result<Vec<Reminder>> {
        let t = read(&self.reminders_path())?;
        let mut v = Vec::new();
        for (i, line) in t.lines().enumerate() {
            let l = line.trim_start();
            let (done, rest) = if let Some(r) = l.strip_prefix("- [ ] ") {
                (false, r)
            } else if let Some(r) = l.strip_prefix("- [x] ").or_else(|| l.strip_prefix("- [X] ")) {
                (true, r)
            } else {
                continue;
            };
            let mut parts: Vec<&str> = rest.split(" · ").collect();
            let date = parts.last().filter(|d| valid_date(d.trim())).map(|d| d.trim().to_string());
            if date.is_some() {
                parts.pop();
            }
            let resource = if parts.len() >= 2 { parts.pop().map(|r| r.trim().to_string()) } else { None };
            v.push(Reminder { text: parts.join(" · ").trim().to_string(), resource, date, done, line: i });
        }
        Ok(v)
    }

    /// Add a pending reminder unless the same text is already pending. Returns whether it was added.
    pub fn add_reminder(&self, text: &str, resource: Option<&str>, date: Option<&str>) -> io::Result<bool> {
        let text = clean(text);
        if text.is_empty() {
            return Ok(false);
        }
        if self.reminders()?.iter().any(|r| !r.done && r.text.to_lowercase() == text.to_lowercase()) {
            return Ok(false);
        }
        let path = self.reminders_path();
        let mut t = read(&path)?;
        if t.is_empty() {
            t = "---\ntype: reminders\n---\n# Reminders\n\n".into();
        }
        if !t.ends_with('\n') {
            t.push('\n');
        }
        let mut line = format!("- [ ] {text}");
        if let Some(r) = resource.map(clean).filter(|r| !r.is_empty()) {
            line.push_str(&format!(" · {r}"));
        }
        if let Some(d) = date.filter(|d| valid_date(d)) {
            line.push_str(&format!(" · {d}"));
        }
        t.push_str(&line);
        t.push('\n');
        write_atomic(&path, &t)?;
        Ok(true)
    }

    /// Tick or untick the reminder on `line` (only its checkbox changes).
    pub fn set_done(&self, line: usize, done: bool) -> io::Result<()> {
        let path = self.reminders_path();
        let t = read(&path)?;
        let mut out = String::with_capacity(t.len());
        let mut found = false;
        for (i, l) in t.split_inclusive('\n').enumerate() {
            if i == line {
                let lead = l.len() - l.trim_start().len();
                let body = &l[lead..];
                if body.starts_with("- [ ] ") || body.starts_with("- [x] ") || body.starts_with("- [X] ") {
                    out.push_str(&l[..lead]);
                    out.push_str(if done { "- [x] " } else { "- [ ] " });
                    out.push_str(&body[6..]);
                    found = true;
                    continue;
                }
            }
            out.push_str(l);
        }
        if !found {
            return Err(io::Error::new(io::ErrorKind::NotFound, "reminder not found"));
        }
        write_atomic(&path, &out)
    }

    pub fn notes(&self, resource: &str) -> io::Result<String> {
        let t = read(&self.notes_path(resource))?;
        Ok(split_front(&t).1.to_string())
    }

    pub fn save_notes(&self, resource: &str, body: &str, date: &str) -> io::Result<()> {
        let path = self.notes_path(resource);
        let old = read(&path)?;
        let front = match split_front(&old).0 {
            "" => format!("---\nresource: {}\n---\n", clean(resource)),
            f => f.to_string(),
        };
        write_atomic(&path, &format!("{front}{body}"))?;
        self.harvest(date, body)?;
        Ok(())
    }

    /// Minutes and best tempo per day for `resource`, newest first, from the daily files.
    pub fn history(&self, resource: &str, limit: usize) -> io::Result<Vec<HistoryRow>> {
        let dir = self.root.join("Journal");
        let mut days: Vec<String> = match fs::read_dir(&dir) {
            Ok(rd) => rd
                .filter_map(|e| e.ok())
                .filter_map(|e| e.file_name().to_str().and_then(|n| n.strip_suffix(".md")).map(String::from))
                .filter(|d| valid_date(d))
                .collect(),
            Err(e) if e.kind() == io::ErrorKind::NotFound => vec![],
            Err(e) => return Err(e),
        };
        days.sort_unstable_by(|a, b| b.cmp(a));
        let want = clean(resource).to_lowercase();
        let mut rows = Vec::new();
        for d in days {
            let t = read(&self.day_path(&d))?;
            let mut row = HistoryRow { date: d.clone(), minutes: 0, max_bpm: None };
            let mut any = false;
            for e in t.lines().filter_map(Entry::parse) {
                if e.resource.to_lowercase() == want {
                    any = true;
                    row.minutes += e.minutes;
                    row.max_bpm = row.max_bpm.max(e.bpm);
                }
            }
            if any {
                rows.push(row);
                if rows.len() >= limit {
                    break;
                }
            }
        }
        Ok(rows)
    }
}

/// Practice totals for the "Today" view.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct Totals {
    pub today: u32,
    /// The last 7 days, today included.
    pub week: u32,
    /// Consecutive days with practice, ending today (or yesterday, if today has none yet).
    pub streak: u32,
}

/// Days since 1970-01-01 for a `YYYY-MM-DD` date (proleptic Gregorian).
pub fn day_number(date: &str) -> Option<i64> {
    if !valid_date(date) {
        return None;
    }
    let y: i64 = date[0..4].parse().ok()?;
    let m: i64 = date[5..7].parse().ok()?;
    let d: i64 = date[8..10].parse().ok()?;
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    Some(era * 146097 + doe - 719468)
}

impl Journal {
    /// Minutes per day over all resources, from the daily files.
    pub fn minutes_by_day(&self) -> io::Result<Vec<(String, u32)>> {
        let dir = self.root.join("Journal");
        let mut days: Vec<String> = match fs::read_dir(&dir) {
            Ok(rd) => rd
                .filter_map(|e| e.ok())
                .filter_map(|e| e.file_name().to_str().and_then(|n| n.strip_suffix(".md")).map(String::from))
                .filter(|d| valid_date(d))
                .collect(),
            Err(e) if e.kind() == io::ErrorKind::NotFound => vec![],
            Err(e) => return Err(e),
        };
        days.sort_unstable();
        let mut out = Vec::new();
        for d in days {
            let m: u32 = read(&self.day_path(&d))?.lines().filter_map(Entry::parse).map(|e| e.minutes).sum();
            out.push((d, m));
        }
        Ok(out)
    }

    /// Every practice line in the journal, oldest day first, with its date. Lines the user wrote by
    /// hand that are not practice entries are skipped.
    pub fn entries(&self) -> io::Result<Vec<(String, Entry)>> {
        let mut out = Vec::new();
        for (d, _) in self.minutes_by_day()? {
            for e in read(&self.day_path(&d))?.lines().filter_map(Entry::parse) {
                out.push((d.clone(), e));
            }
        }
        Ok(out)
    }

    pub fn totals(&self, today: &str) -> io::Result<Totals> {
        let Some(t) = day_number(today) else { return Ok(Totals::default()) };
        let by_day: std::collections::HashMap<i64, u32> =
            self.minutes_by_day()?.into_iter().filter_map(|(d, m)| Some((day_number(&d)?, m))).collect();
        let at = |n: i64| by_day.get(&n).copied().unwrap_or(0);
        let mut streak = 0;
        let mut n = if at(t) > 0 { t } else { t - 1 };
        while at(n) > 0 {
            streak += 1;
            n -= 1;
        }
        Ok(Totals { today: at(t), week: (0..7).map(|i| at(t - i)).sum(), streak })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn e(resource: &str, min: u32, bpm: Option<u32>) -> Entry {
        Entry { time: "21:15".into(), resource: resource.into(), minutes: min, bpm, rating: Some(4), note: None }
    }

    #[test]
    fn entries_lists_every_day_in_order() {
        let dir = tempfile::tempdir().unwrap();
        let j = Journal::new(dir.path());
        j.append("2026-12-08", &e("Skyline", 10, None)).unwrap();
        j.append("2026-12-07", &e("Drift", 18, Some(104))).unwrap();
        j.append("2026-12-08", &e("Drift", 5, Some(108))).unwrap();
        let all = j.entries().unwrap();
        let got: Vec<(&str, &str, u32)> = all.iter().map(|(d, e)| (d.as_str(), e.resource.as_str(), e.minutes)).collect();
        assert_eq!(got, vec![("2026-12-07", "Drift", 18), ("2026-12-08", "Skyline", 10), ("2026-12-08", "Drift", 5)]);
    }

    #[test]
    fn entry_round_trip() {
        let x = Entry { note: Some("subir 4 bpm".into()), ..e("Estudio op. 60 n.º 3", 18, Some(104)) };
        assert_eq!(x.line(), "- 21:15 · Estudio op. 60 n.º 3 · 18 min · 104 bpm · clean 4/5 · subir 4 bpm");
        // Lines written before the switch to English still parse.
        assert_eq!(Entry::parse("- 21:15 · Drift · 18 min · limpieza 3/5").unwrap().rating, Some(3));
        assert_eq!(Entry::parse(&x.line()), Some(x));
        assert_eq!(Entry::parse("- comprar cuerdas"), None);
        assert_eq!(Entry::parse("# Journal"), None);
    }

    #[test]
    fn separators_in_text_cannot_break_a_line() {
        let x = Entry { note: Some("a · b\nc".into()), ..e("Drift", 5, None) };
        assert_eq!(Entry::parse(&x.line()).unwrap().note.as_deref(), Some("a, b c"));
    }

    #[test]
    fn append_creates_the_day_and_never_rewrites_it() {
        let dir = tempfile::tempdir().unwrap();
        let j = Journal::new(dir.path());
        j.append("2026-12-07", &e("Drift", 18, Some(104))).unwrap();
        let first = fs::read_to_string(j.day_path("2026-12-07")).unwrap();
        assert!(first.starts_with("---\ndate: 2026-12-07\n---\n# Journal · December 7, 2026\n"));
        // The user writes something by hand, then the Hub appends again.
        fs::write(j.day_path("2026-12-07"), format!("{first}Me costó el compás 24.")).unwrap();
        j.append("2026-12-07", &e("Skyline", 10, None)).unwrap();
        let t = fs::read_to_string(j.day_path("2026-12-07")).unwrap();
        assert!(t.starts_with(&first));
        assert!(t.contains("Me costó el compás 24.\n- 21:15 · Skyline · 10 min · clean 4/5\n"));
    }

    #[test]
    fn save_day_keeps_frontmatter_and_harvests_next_time() {
        let dir = tempfile::tempdir().unwrap();
        let j = Journal::new(dir.path());
        j.append("2026-12-07", &e("Drift", 18, Some(104))).unwrap();
        let body = j.day("2026-12-07").unwrap();
        assert!(body.starts_with("# Journal"));
        j.save_day("2026-12-07", &format!("{body}\nNEXT TIME: revisar tensión de pulgar en el compás 24\n- proxima vez: metrónomo a 110\n")).unwrap();
        assert!(fs::read_to_string(j.day_path("2026-12-07")).unwrap().starts_with("---\ndate: 2026-12-07\n---\n"));
        let r = j.reminders().unwrap();
        assert_eq!(r.iter().map(|r| r.text.as_str()).collect::<Vec<_>>(), ["revisar tensión de pulgar en el compás 24", "metrónomo a 110"]);
        // Saving again does not duplicate.
        j.save_day("2026-12-07", &j.day("2026-12-07").unwrap()).unwrap();
        assert_eq!(j.reminders().unwrap().len(), 2);
    }

    #[test]
    fn reminders_tick_only_their_checkbox() {
        let dir = tempfile::tempdir().unwrap();
        let j = Journal::new(dir.path());
        assert!(j.add_reminder("Cambiar cuerdas", None, Some("2026-12-07")).unwrap());
        assert!(j.add_reminder("Pulgar en compás 24", Some("Drift"), Some("2026-12-08")).unwrap());
        assert!(!j.add_reminder("cambiar cuerdas", None, None).unwrap(), "duplicate");
        let r = j.reminders().unwrap();
        assert_eq!(r[1].resource.as_deref(), Some("Drift"));
        assert_eq!(r[1].date.as_deref(), Some("2026-12-08"));
        let before = fs::read_to_string(dir.path().join("Reminders/pending.md")).unwrap();
        j.set_done(r[0].line, true).unwrap();
        let after = fs::read_to_string(dir.path().join("Reminders/pending.md")).unwrap();
        assert_eq!(before.replacen("- [ ] Cambiar", "- [x] Cambiar", 1), after);
        assert!(j.reminders().unwrap()[0].done);
        // Done reminders do not block adding the same text again.
        assert!(j.add_reminder("Cambiar cuerdas", None, None).unwrap());
    }

    #[test]
    fn history_sums_per_day_newest_first() {
        let dir = tempfile::tempdir().unwrap();
        let j = Journal::new(dir.path());
        j.append("2026-12-06", &e("Drift", 10, Some(96))).unwrap();
        j.append("2026-12-07", &e("Drift", 18, Some(104))).unwrap();
        j.append("2026-12-07", &e("Skyline", 30, Some(150))).unwrap();
        j.append("2026-12-07", &e("drift", 5, Some(100))).unwrap();
        let h = j.history("Drift", 10).unwrap();
        assert_eq!(h, vec![
            HistoryRow { date: "2026-12-07".into(), minutes: 23, max_bpm: Some(104) },
            HistoryRow { date: "2026-12-06".into(), minutes: 10, max_bpm: Some(96) },
        ]);
        assert!(j.history("Nada", 10).unwrap().is_empty());
    }

    #[test]
    fn notes_per_resource() {
        let dir = tempfile::tempdir().unwrap();
        let j = Journal::new(dir.path());
        assert_eq!(j.notes("06 ERRA - DRIFT GP").unwrap(), "");
        j.save_notes("06 ERRA - DRIFT GP", "Ataque más suave en el puente.\n", "2026-12-07").unwrap();
        assert_eq!(j.notes("06 ERRA - DRIFT GP").unwrap(), "Ataque más suave en el puente.\n");
        assert!(j.notes_path("a/b:c").ends_with("Notes/a b c.md"));
    }

    #[test]
    fn dates() {
        assert_eq!(long_date("2026-01-31"), "January 31, 2026");
        assert!(Journal::new("/tmp/x").save_day("2026-1-1", "").is_err());
    }
    #[test]
    fn totals_and_streak() {
        let dir = tempfile::tempdir().unwrap();
        let j = Journal::new(dir.path());
        assert_eq!(day_number("1970-01-01"), Some(0));
        assert_eq!(day_number("2026-03-01").unwrap() - day_number("2026-02-28").unwrap(), 1);
        assert_eq!(day_number("2024-03-01").unwrap() - day_number("2024-02-28").unwrap(), 2);
        for (d, m) in [("2026-11-30", 30), ("2026-12-01", 20), ("2026-12-02", 15), ("2026-12-05", 40), ("2026-12-06", 10), ("2026-12-07", 25)] {
            j.append(d, &e("Drift", m, None)).unwrap();
        }
        let t = j.totals("2026-12-07").unwrap();
        assert_eq!(t, Totals { today: 25, week: 20 + 15 + 40 + 10 + 25, streak: 3 });
        // Nothing yet today: the streak still counts up to yesterday.
        assert_eq!(j.totals("2026-12-08").unwrap(), Totals { today: 0, week: 15 + 40 + 10 + 25, streak: 3 });
        assert_eq!(j.totals("2026-12-10").unwrap().streak, 0);
        assert_eq!(j.totals("2026-12-02").unwrap().streak, 3);
    }

}
