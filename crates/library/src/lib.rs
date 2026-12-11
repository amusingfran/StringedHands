//! The library: tabs, methods, videos, playlists, routines, journal and notes under the data folder,
//! indexed in SQLite + FTS5 for ⌘K search. The files are the source of truth; the index is a cache
//! that can be deleted at any time and is rebuilt by `refresh()`. There are no file watchers:
//! `refresh()` walks the folders and compares size + mtime, so it is cheap to call when the window
//! becomes active.

pub mod calibre;
pub mod epub;
pub mod files;
pub mod packs;
pub mod techniques;

use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

use rusqlite::{Connection, OptionalExtension, params};

pub use files::{Exercise, Routine, RoutineBlock, Segment, Video};

pub const TABS: &str = "Tabs";
pub const METHODS: &str = "Methods";
pub const VIDEOS: &str = "Videos";
/// Practice audio: the tracks that come with books, backing tracks, songs to play along with.
pub const AUDIO: &str = "Audio";
pub const PLAYLISTS: &str = "Playlists";
pub const ROUTINES: &str = "Routines";
pub const JOURNAL: &str = "Journal";
pub const NOTES: &str = "Notes";
pub const TAGS_FILE: &str = "Tags.md";

pub const TAB_EXT: &[&str] = &["gp", "gpx", "gp5", "gp4", "gp3", "ly"];
pub const METHOD_EXT: &[&str] = &["pdf", "epub"];
pub const AUDIO_EXT: &[&str] = &["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "caf"];

const FOLDERS: &[&str] = &[TABS, METHODS, VIDEOS, AUDIO, PLAYLISTS, ROUTINES, JOURNAL, NOTES];

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Kind {
    Tab,
    Method,
    Chapter,
    Exercise,
    Video,
    Segment,
    Playlist,
    Routine,
    Journal,
    Note,
    Audio,
}

impl Kind {
    pub fn code(self) -> &'static str {
        match self {
            Kind::Tab => "tab",
            Kind::Method => "method",
            Kind::Chapter => "chapter",
            Kind::Exercise => "exercise",
            Kind::Video => "video",
            Kind::Segment => "segment",
            Kind::Playlist => "playlist",
            Kind::Routine => "routine",
            Kind::Journal => "journal",
            Kind::Note => "note",
            Kind::Audio => "audio",
        }
    }

    pub fn from_code(s: &str) -> Option<Kind> {
        Some(match s {
            "tab" => Kind::Tab,
            "method" => Kind::Method,
            "chapter" => Kind::Chapter,
            "exercise" => Kind::Exercise,
            "video" => Kind::Video,
            "segment" => Kind::Segment,
            "playlist" => Kind::Playlist,
            "routine" => Kind::Routine,
            "journal" => Kind::Journal,
            "note" => Kind::Note,
            "audio" => Kind::Audio,
            _ => return None,
        })
    }
}

/// One search result / list row.
#[derive(Debug, Clone, PartialEq)]
pub struct Item {
    pub kind: Kind,
    /// The file to open, relative to the data folder (for a chapter or exercise: the book).
    pub path: String,
    pub title: String,
    /// Shown on the right of a result: "Tabs · Metal", "Speed Mechanics · p. 34".
    pub location: String,
    /// Where inside the file: `p=34`, a segment name.
    pub anchor: Option<String>,
    pub tags: Vec<String>,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct ScanStats {
    pub files: u32,
    pub changed: u32,
    pub removed: u32,
    /// PDFs and EPUBs whose chapters are not known yet: the app reads their contents and calls `set_chapters`.
    pub need_chapters: Vec<String>,
    /// Books taken from the Calibre library (0 when none is set or it cannot be read).
    pub calibre_books: u32,
    /// Why the Calibre library could not be read, if it could not.
    pub calibre_error: Option<String>,
}

#[derive(Debug)]
pub enum Error {
    Io(io::Error),
    Db(rusqlite::Error),
    Invalid(String),
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Error::Io(e) => write!(f, "{e}"),
            Error::Db(e) => write!(f, "index: {e}"),
            Error::Invalid(s) => write!(f, "{s}"),
        }
    }
}

impl std::error::Error for Error {}
impl From<io::Error> for Error {
    fn from(e: io::Error) -> Self { Error::Io(e) }
}
impl From<rusqlite::Error> for Error {
    fn from(e: rusqlite::Error) -> Self { Error::Db(e) }
}

pub type Result<T> = std::result::Result<T, Error>;

pub struct Library {
    root: PathBuf,
    db: Connection,
}

impl Library {
    /// Open (or create) the index at `index_path` for the data folder `root`.
    pub fn open(root: impl Into<PathBuf>, index_path: &Path) -> Result<Library> {
        if let Some(d) = index_path.parent() {
            fs::create_dir_all(d)?;
        }
        let db = Connection::open(index_path)?;
        db.pragma_update(None, "journal_mode", "WAL")?;
        let mut l = Library { root: root.into(), db };
        l.migrate()?;
        Ok(l)
    }

    pub fn in_memory(root: impl Into<PathBuf>) -> Result<Library> {
        let mut l = Library { root: root.into(), db: Connection::open_in_memory()? };
        l.migrate()?;
        Ok(l)
    }

    pub fn root(&self) -> &Path { &self.root }

    fn migrate(&mut self) -> Result<()> {
        self.db.execute_batch(
            "CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
             CREATE TABLE IF NOT EXISTS files (path TEXT PRIMARY KEY, size INTEGER, mtime INTEGER, chapters INTEGER NOT NULL DEFAULT 0);
             CREATE TABLE IF NOT EXISTS items (
                id INTEGER PRIMARY KEY,
                kind TEXT NOT NULL,
                path TEXT NOT NULL,
                owner TEXT NOT NULL,
                title TEXT NOT NULL,
                location TEXT NOT NULL,
                anchor TEXT,
                tags TEXT NOT NULL DEFAULT '',
                body TEXT NOT NULL DEFAULT '',
                sort INTEGER NOT NULL DEFAULT 0);
             CREATE TABLE IF NOT EXISTS techniques (tag TEXT NOT NULL, path TEXT NOT NULL, anchor TEXT NOT NULL DEFAULT '');
             CREATE INDEX IF NOT EXISTS techniques_tag ON techniques(tag);
             CREATE INDEX IF NOT EXISTS items_owner ON items(owner);
             CREATE INDEX IF NOT EXISTS items_kind ON items(kind);
             CREATE VIRTUAL TABLE IF NOT EXISTS fts USING fts5(
                title, tags, body, content='items', content_rowid='id',
                tokenize='unicode61 remove_diacritics 2');
             CREATE TRIGGER IF NOT EXISTS items_ai AFTER INSERT ON items BEGIN
                INSERT INTO fts(rowid, title, tags, body) VALUES (new.id, new.title, new.tags, new.body);
             END;
             CREATE TRIGGER IF NOT EXISTS items_ad AFTER DELETE ON items BEGIN
                INSERT INTO fts(fts, rowid, title, tags, body) VALUES ('delete', old.id, old.title, old.tags, old.body);
             END;
             CREATE TRIGGER IF NOT EXISTS items_au AFTER UPDATE ON items BEGIN
                INSERT INTO fts(fts, rowid, title, tags, body) VALUES ('delete', old.id, old.title, old.tags, old.body);
                INSERT INTO fts(rowid, title, tags, body) VALUES (new.id, new.title, new.tags, new.body);
             END;",
        )?;
        // A different data folder means a different library: start over.
        let root = self.root.to_string_lossy().into_owned();
        let old: Option<String> = self.db.query_row("SELECT value FROM meta WHERE key='root'", [], |r| r.get(0)).optional()?;
        // Version 2 cleans chapter titles: read every book's contents again.
        let v: Option<String> = self.db.query_row("SELECT value FROM meta WHERE key='chapters'", [], |r| r.get(0)).optional()?;
        if v.as_deref() != Some("2") {
            self.db.execute_batch("UPDATE files SET chapters = 0; INSERT OR REPLACE INTO meta(key, value) VALUES ('chapters', '2');")?;
        }
        if old.as_deref() != Some(root.as_str()) {
            self.db.execute_batch("DELETE FROM items; DELETE FROM files; DELETE FROM techniques;")?;
            self.db.execute("INSERT OR REPLACE INTO meta(key, value) VALUES ('root', ?1)", [root])?;
        }
        Ok(())
    }

    fn abs(&self, rel: &str) -> PathBuf { self.root.join(rel) }

    // MARK: Scanning

    /// Walk the library folders and reindex what changed since the last call.
    pub fn refresh(&mut self) -> Result<ScanStats> {
        let mut found: BTreeMap<String, (i64, i64)> = BTreeMap::new();
        for folder in FOLDERS {
            walk(&self.root, &self.root.join(folder), &mut found)?;
        }
        let tags_path = self.abs(TAGS_FILE);
        if let Ok(m) = fs::metadata(&tags_path) {
            found.insert(TAGS_FILE.into(), stamp(&m));
        }
        let map_path = self.abs(techniques::FILE);
        if let Ok(m) = fs::metadata(&map_path) {
            found.insert(techniques::FILE.into(), stamp(&m));
        }
        // Calibre books are keyed by absolute path; a change to metadata.db (new tags, new books)
        // changes every stamp, so all of them are reindexed.
        let (calibre_root, calibre_tags) = self.calibre()?;
        let mut calibre: HashMap<String, calibre::CalibreBook> = HashMap::new();
        let mut calibre_error = None;
        if let Some(root) = &calibre_root {
            let root = Path::new(root);
            let db_mtime = fs::metadata(root.join("metadata.db")).map(|m| stamp(&m).1).unwrap_or(0);
            match calibre::books(root, &calibre_tags) {
                Ok(books) => {
                    for b in books {
                        if let Ok(m) = fs::metadata(&b.file) {
                            let (size, mtime) = stamp(&m);
                            found.insert(b.file.clone(), (size, mtime.max(db_mtime)));
                            calibre.insert(b.file.clone(), b);
                        }
                    }
                }
                Err(e) => calibre_error = Some(e.to_string()),
            }
        }

        let known: HashMap<String, (i64, i64)> = {
            let mut st = self.db.prepare("SELECT path, size, mtime FROM files")?;
            st.query_map([], |r| Ok((r.get::<_, String>(0)?, (r.get(1)?, r.get(2)?))))?.collect::<rusqlite::Result<_>>()?
        };

        let mut stats = ScanStats {
            files: found.keys().filter(|p| *p != TAGS_FILE && *p != techniques::FILE).count() as u32,
            calibre_books: calibre.len() as u32,
            calibre_error,
            ..Default::default()
        };
        let tags_changed = found.get(TAGS_FILE) != known.get(TAGS_FILE);
        let map_changed = found.get(techniques::FILE) != known.get(techniques::FILE);
        let file_tags = tag_map(&files::read(&tags_path)?);
        let tx = self.db.transaction()?;
        for path in known.keys().filter(|p| !found.contains_key(*p)) {
            tx.execute("DELETE FROM items WHERE owner = ?1", [path])?;
            tx.execute("DELETE FROM files WHERE path = ?1", [path])?;
            if path != TAGS_FILE && path != techniques::FILE {
                stats.removed += 1;
            }
        }
        for (path, st) in &found {
            if known.get(path) == Some(st) {
                continue;
            }
            if path != TAGS_FILE && path != techniques::FILE {
                stats.changed += 1;
            }
            tx.execute("DELETE FROM items WHERE owner = ?1", [path])?;
            if path == techniques::FILE {
                tx.execute(
                    "INSERT INTO files(path, size, mtime, chapters) VALUES (?1, ?2, ?3, 1)
                     ON CONFLICT(path) DO UPDATE SET size=excluded.size, mtime=excluded.mtime",
                    params![path, st.0, st.1],
                )?;
                continue;
            }
            for (i, it) in items_for(&self.root, path, &file_tags, &calibre)?.into_iter().enumerate() {
                insert(&tx, path, &it, i as i64)?;
            }
            tx.execute(
                "INSERT INTO files(path, size, mtime, chapters) VALUES (?1, ?2, ?3, 0)
                 ON CONFLICT(path) DO UPDATE SET size=excluded.size, mtime=excluded.mtime, chapters=0",
                params![path, st.0, st.1],
            )?;
        }
        if tags_changed {
            // Files that cannot carry frontmatter take their tags from Tags.md.
            let mut st = tx.prepare("SELECT id, path FROM items WHERE kind IN ('tab', 'method', 'chapter', 'exercise', 'audio')")?;
            let rows: Vec<(i64, String)> = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<_>>()?;
            drop(st);
            for (id, path) in rows {
                let mut t = calibre.get(&path).map(calibre_tags_of).unwrap_or_default();
                for x in file_tags.get(&path).cloned().unwrap_or_default() {
                    if !t.contains(&x) {
                        t.push(x);
                    }
                }
                let t = t.join(" ");
                tx.execute("UPDATE items SET tags = ?1 WHERE id = ?2 AND tags != ?1", params![t, id])?;
            }
        }
        if map_changed {
            tx.execute("DELETE FROM techniques", [])?;
            for (name, links) in techniques::parse(&files::read(&map_path)?) {
                let tag = files::normalize_tag(&name);
                for (path, anchor) in links {
                    tx.execute("INSERT INTO techniques(tag, path, anchor) VALUES (?1, ?2, ?3)", params![tag, path, anchor.unwrap_or_default()])?;
                }
            }
        }
        tx.commit()?;

        let mut st = self.db.prepare("SELECT path FROM files WHERE chapters = 0 AND (lower(path) LIKE '%.pdf' OR lower(path) LIKE '%.epub') ORDER BY path")?;
        stats.need_chapters = st.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?;
        Ok(stats)
    }

    /// Store a book's outline (title, 1-based page; for an EPUB, 1-based section) as searchable chapters.
    pub fn set_chapters(&mut self, method: &str, chapters: &[(String, u32)]) -> Result<()> {
        let (book, tags): (String, String) = self
            .db
            .query_row("SELECT title, tags FROM items WHERE owner = ?1 AND kind = 'method'", [method], |r| Ok((r.get(0)?, r.get(1)?)))
            .optional()?
            .unwrap_or_else(|| (title_of(method), String::new()));
        let unit = if ext(method) == "epub" { "§" } else { "p." };
        // Outlines carry line breaks, and some are bare page numbers: keep titles a reader can use.
        let chapters: Vec<(String, u32)> = chapters
            .iter()
            .map(|(t, p)| (t.split_whitespace().collect::<Vec<_>>().join(" "), *p))
            .filter(|(t, _)| t.chars().any(|c| c.is_alphabetic()))
            .collect();
        let tx = self.db.transaction()?;
        tx.execute("DELETE FROM items WHERE owner = ?1 AND kind = 'chapter'", [method])?;
        for (i, (title, page)) in chapters.iter().enumerate() {
            tx.execute(
                "INSERT INTO items(kind, path, owner, title, location, anchor, tags, body, sort) VALUES ('chapter', ?1, ?1, ?2, ?3, ?4, ?5, '', ?6)",
                params![method, title, format!("{book} · {unit} {page}"), format!("p={page}"), tags, 1000 + i as i64],
            )?;
        }
        tx.execute("UPDATE files SET chapters = 1 WHERE path = ?1", [method])?;
        tx.commit()?;
        Ok(())
    }

    // MARK: Calibre

    /// The Calibre library in use (absolute path) and the tags that select its books.
    pub fn calibre(&self) -> Result<(Option<String>, Vec<String>)> {
        let get = |k: &str| -> Result<Option<String>> {
            Ok(self.db.query_row("SELECT value FROM meta WHERE key = ?1", [k], |r| r.get(0)).optional()?)
        };
        let root = get("calibre")?.filter(|r| !r.is_empty());
        let tags = match get("calibre_tags")? {
            Some(t) => t.split(',').map(|t| t.trim().to_string()).filter(|t| !t.is_empty()).collect(),
            None => calibre::DEFAULT_TAGS.iter().map(|t| t.to_string()).collect(),
        };
        Ok((root, tags))
    }

    /// Use (or stop using, with `None`) a Calibre library; `tags` empty takes every book.
    pub fn set_calibre(&mut self, root: Option<&str>, tags: &[String]) -> Result<ScanStats> {
        self.db.execute("INSERT OR REPLACE INTO meta(key, value) VALUES ('calibre', ?1)", [root.unwrap_or("")])?;
        self.db.execute("INSERT OR REPLACE INTO meta(key, value) VALUES ('calibre_tags', ?1)", [tags.join(", ")])?;
        self.refresh()
    }

    // MARK: Technique map

    /// Write a first `Techniques.md` from the chapter titles of every book. Refuses to replace one
    /// that exists. Returns its path.
    pub fn draft_techniques(&mut self) -> Result<String> {
        let path = self.abs(techniques::FILE);
        if path.exists() {
            return Err(Error::Invalid(format!("{} already exists; edit it instead.", techniques::FILE)));
        }
        let rows: Vec<(String, String, String, String)> = {
            let mut st = self.db.prepare(
                "SELECT c.path, m.title, c.title, c.anchor FROM items c JOIN items m ON m.owner = c.path AND m.kind = 'method'
                 WHERE c.kind IN ('chapter', 'exercise') AND c.anchor LIKE 'p=%' ORDER BY m.title, c.sort",
            )?;
            st.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))?.collect::<rusqlite::Result<_>>()?
        };
        let refs: Vec<techniques::ChapterRef> = rows
            .iter()
            .filter_map(|(p, b, t, a)| Some(techniques::ChapterRef { path: p, book: b, title: t, page: a.strip_prefix("p=")?.parse().ok()? }))
            .collect();
        files::write_atomic(&path, &techniques::draft(&refs))?;
        self.refresh()?;
        Ok(techniques::FILE.to_string())
    }

    // MARK: Queries

    /// Prefix search over titles, tags and text; ranked with titles first.
    pub fn search(&self, query: &str, limit: u32) -> Result<Vec<Item>> {
        let terms: Vec<String> = query
            .split(|c: char| !c.is_alphanumeric())
            .filter(|t| !t.is_empty())
            .map(|t| format!("\"{t}\"*"))
            .collect();
        if terms.is_empty() {
            return Ok(vec![]);
        }
        let mut st = self.db.prepare(
            "SELECT items.kind, items.path, items.title, items.location, items.anchor, items.tags
             FROM fts JOIN items ON items.id = fts.rowid
             WHERE fts MATCH ?1 ORDER BY bm25(fts, 10.0, 4.0, 1.0) LIMIT ?2",
        )?;
        let rows = st.query_map(params![terms.join(" AND "), limit], row_item)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn list(&self, kind: Kind) -> Result<Vec<Item>> {
        let order = if kind == Kind::Journal { "path DESC" } else { "path, sort" };
        let mut st = self.db.prepare(&format!(
            "SELECT kind, path, title, location, anchor, tags FROM items WHERE kind = ?1 ORDER BY {order}"
        ))?;
        let rows = st.query_map([kind.code()], row_item)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn tagged(&self, tag: &str) -> Result<Vec<Item>> {
        let tag = files::normalize_tag(tag);
        // Tags from the files, plus the chapters and books the technique map links to the tag.
        let mut st = self.db.prepare(
            "SELECT kind, path, title, location, anchor, tags FROM items
             WHERE (' ' || tags || ' ') LIKE ?1 AND kind NOT IN ('chapter', 'segment')
             UNION
             SELECT i.kind, i.path, i.title, i.location, i.anchor, i.tags FROM items i JOIN techniques t ON t.path = i.path
             WHERE t.tag = ?2 AND ((t.anchor = '' AND i.kind = 'method') OR (t.anchor != '' AND i.anchor = t.anchor AND i.kind IN ('chapter', 'exercise')))
             ORDER BY 1, 2",
        )?;
        let rows = st.query_map(params![format!("% {tag} %"), tag], row_item)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Every tag with the number of files that carry it.
    pub fn all_tags(&self) -> Result<Vec<(String, u32)>> {
        let mut st = self.db.prepare("SELECT tags FROM items WHERE tags != '' AND kind NOT IN ('chapter', 'segment', 'exercise')")?;
        let mut counts: BTreeMap<String, u32> = BTreeMap::new();
        for t in st.query_map([], |r| r.get::<_, String>(0))? {
            for tag in t?.split_whitespace() {
                *counts.entry(tag.to_string()).or_default() += 1;
            }
        }
        let mut st = self.db.prepare("SELECT tag, count(*) FROM techniques GROUP BY tag")?;
        for r in st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, u32>(1)?)))? {
            let (t, n) = r?;
            *counts.entry(t).or_default() += n;
        }
        Ok(counts.into_iter().collect())
    }

    pub fn tags_of(&self, rel: &str) -> Result<Vec<String>> {
        if rel.ends_with(".md") {
            let (front, _) = files::split(&files::read(&self.abs(rel))?);
            return Ok(front_tags(&front));
        }
        Ok(tag_map(&files::read(&self.abs(TAGS_FILE))?).remove(rel).unwrap_or_default())
    }

    /// Replace a file's tags: in its frontmatter for Markdown, in `Tags.md` for everything else.
    pub fn set_tags(&mut self, rel: &str, tags: &[String]) -> Result<()> {
        let mut clean: Vec<String> = Vec::new();
        for t in tags.iter().map(|t| files::normalize_tag(t)).filter(|t| !t.is_empty()) {
            if !clean.contains(&t) {
                clean.push(t);
            }
        }
        if rel.ends_with(".md") {
            let path = self.abs(rel);
            let text = files::read(&path)?;
            let (mut front, body) = files::split(&text);
            front.set("tags", files::list_value(&clean));
            files::write_atomic(&path, &format!("{}{}", front.render(), body))?;
        } else {
            let path = self.abs(TAGS_FILE);
            let mut rows = files::parse_tags_file(&files::read(&path)?);
            match rows.iter_mut().find(|(p, _)| p == rel) {
                Some(r) => r.1 = clean,
                None => rows.push((rel.to_string(), clean)),
            }
            rows.sort();
            files::write_atomic(&path, &files::render_tags_file(&rows))?;
        }
        self.refresh()?;
        Ok(())
    }

    pub fn exercises(&self, method: &str) -> Result<Vec<Exercise>> {
        Ok(files::parse_exercises(&files::read(&self.abs(&files::exercises_path(method)))?))
    }

    /// Append an exercise to `<book>.exercises.md` (created with a `method:` frontmatter).
    pub fn add_exercise(&mut self, method: &str, e: &Exercise) -> Result<()> {
        if e.name.trim().is_empty() || e.page == 0 {
            return Err(Error::Invalid("An exercise needs a name and a page.".into()));
        }
        let path = self.abs(&files::exercises_path(method));
        let mut text = files::read(&path)?;
        if text.is_empty() {
            text = format!("---\nmethod: {method}\n---\n# {} · exercises\n\n", title_of(method));
        }
        if !text.ends_with('\n') {
            text.push('\n');
        }
        text.push_str(&files::exercise_line(e));
        text.push('\n');
        files::write_atomic(&path, &text)?;
        self.refresh()?;
        Ok(())
    }

    pub fn video(&self, rel: &str) -> Result<Video> {
        files::parse_video(&files::read(&self.abs(rel))?).ok_or_else(|| Error::Invalid(format!("{rel} has no url.")))
    }

    /// Write a video file; `rel = None` picks a new unique name from the title. Returns the path.
    pub fn save_video(&mut self, rel: Option<&str>, v: &Video) -> Result<String> {
        let rel = match rel {
            Some(r) => r.to_string(),
            None => {
                let base = file_safe(&v.title);
                let base = if base.is_empty() { "Video".to_string() } else { base };
                let mut n = 1;
                loop {
                    let name = if n == 1 { format!("{VIDEOS}/{base}.md") } else { format!("{VIDEOS}/{base} {n}.md") };
                    if !self.abs(&name).exists() {
                        break name;
                    }
                    n += 1;
                }
            }
        };
        files::write_atomic(&self.abs(&rel), &files::render_video(v))?;
        self.refresh()?;
        Ok(rel)
    }

    pub fn routine(&self, rel: &str) -> Result<Routine> {
        Ok(files::parse_routine(&title_of(rel), &files::read(&self.abs(rel))?))
    }

    pub fn playlist(&self, rel: &str) -> Result<(String, Vec<String>)> {
        let (t, items) = files::parse_playlist(&files::read(&self.abs(rel))?);
        Ok((if t.is_empty() { title_of(rel) } else { t }, items))
    }
}

// MARK: Helpers

fn row_item(r: &rusqlite::Row) -> rusqlite::Result<Item> {
    let tags: String = r.get(5)?;
    Ok(Item {
        kind: Kind::from_code(&r.get::<_, String>(0)?).unwrap_or(Kind::Note),
        path: r.get(1)?,
        title: r.get(2)?,
        location: r.get(3)?,
        anchor: r.get(4)?,
        tags: tags.split_whitespace().map(String::from).collect(),
    })
}

fn insert(tx: &rusqlite::Transaction, owner: &str, it: &Indexed, sort: i64) -> rusqlite::Result<()> {
    tx.execute(
        "INSERT INTO items(kind, path, owner, title, location, anchor, tags, body, sort) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
        params![it.item.kind.code(), it.item.path, owner, it.item.title, it.item.location, it.item.anchor, it.item.tags.join(" "), it.body, sort],
    )?;
    Ok(())
}

fn stamp(m: &fs::Metadata) -> (i64, i64) {
    let mtime = m.modified().ok().and_then(|t| t.duration_since(UNIX_EPOCH).ok()).map(|d| d.as_millis() as i64).unwrap_or(0);
    (m.len() as i64, mtime)
}

fn skip(name: &str) -> bool { name.starts_with('.') || name.ends_with('~') }

fn walk(root: &Path, dir: &Path, out: &mut BTreeMap<String, (i64, i64)>) -> io::Result<()> {
    let rd = match fs::read_dir(dir) {
        Ok(rd) => rd,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(e) => return Err(e),
    };
    for entry in rd {
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if skip(&name) {
            continue;
        }
        let path = entry.path();
        let ft = entry.file_type()?;
        if ft.is_dir() {
            walk(root, &path, out)?;
        } else if ft.is_file() {
            let rel = path.strip_prefix(root).unwrap_or(&path).to_string_lossy().replace('\\', "/");
            if indexable(&rel) {
                out.insert(rel, stamp(&entry.metadata()?));
            }
        }
    }
    Ok(())
}

fn ext(rel: &str) -> String { Path::new(rel).extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default() }

fn top(rel: &str) -> &str { rel.split('/').next().unwrap_or("") }

fn indexable(rel: &str) -> bool {
    let e = ext(rel);
    match top(rel) {
        TABS => TAB_EXT.contains(&e.as_str()),
        METHODS => METHOD_EXT.contains(&e.as_str()) || rel.ends_with(".exercises.md"),
        AUDIO => AUDIO_EXT.contains(&e.as_str()),
        _ => e == "md",
    }
}

/// File name without extension (and without `.exercises`).
pub fn title_of(rel: &str) -> String {
    let name = Path::new(rel).file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
    name.strip_suffix(".exercises").map(String::from).unwrap_or(name)
}

/// A title that can be a file name.
pub fn file_safe(s: &str) -> String {
    let spaced: String = s
        .chars()
        .map(|c| if matches!(c, '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' | '#' | '[' | ']') { ' ' } else { c })
        .collect();
    spaced.split_whitespace().collect::<Vec<_>>().join(" ").trim_start_matches('.').chars().take(80).collect()
}

/// "Tabs/Metal/Drift.gpx" → "Tabs · Metal".
fn folder_of(rel: &str) -> String {
    let parts: Vec<&str> = rel.split('/').collect();
    parts[..parts.len().saturating_sub(1)].join(" · ")
}

fn tag_map(text: &str) -> HashMap<String, Vec<String>> {
    files::parse_tags_file(text).into_iter().map(|(p, t)| (p, t.iter().map(|t| files::normalize_tag(t)).collect())).collect()
}

fn front_tags(front: &files::Front) -> Vec<String> {
    front.list("tags").iter().map(|t| files::normalize_tag(t)).filter(|t| !t.is_empty()).collect()
}

fn calibre_tags_of(b: &calibre::CalibreBook) -> Vec<String> {
    b.tags.iter().map(|t| files::normalize_tag(t)).filter(|t| !t.is_empty()).collect()
}

struct Indexed {
    item: Item,
    body: String,
}

fn entry(kind: Kind, path: &str, title: String, location: String, anchor: Option<String>, tags: Vec<String>, body: String) -> Indexed {
    Indexed { item: Item { kind, path: path.to_string(), title, location, anchor, tags }, body }
}

/// What one file contributes to the index.
fn items_for(
    root: &Path,
    rel: &str,
    file_tags: &HashMap<String, Vec<String>>,
    calibre: &HashMap<String, calibre::CalibreBook>,
) -> Result<Vec<Indexed>> {
    let tags_for = |p: &str| file_tags.get(p).cloned().unwrap_or_default();
    if let Some(b) = calibre.get(rel) {
        let mut tags = calibre_tags_of(b);
        for t in tags_for(rel) {
            if !tags.contains(&t) {
                tags.push(t);
            }
        }
        let loc = if b.author.is_empty() { "Calibre".to_string() } else { format!("Calibre · {}", b.author) };
        return Ok(vec![entry(Kind::Method, rel, b.title.clone(), loc, None, tags, b.author.clone())]);
    }
    let read = || files::read(&root.join(rel));
    let mut out = Vec::new();
    match top(rel) {
        TABS => {
            // LilyPond exercises carry their own title; Guitar Pro files are named by file.
            let title = if rel.ends_with(".ly") {
                std::fs::read(root.join(rel)).ok().and_then(|b| gp_format::ly::title(&b)).unwrap_or_else(|| title_of(rel))
            } else {
                title_of(rel)
            };
            out.push(entry(Kind::Tab, rel, title, folder_of(rel), None, tags_for(rel), String::new()))
        }
        METHODS if rel.ends_with(".exercises.md") => {
            let text = read()?;
            let (front, _) = files::split(&text);
            // The exercises belong to the book they mark; fall back to the PDF next to the file.
            let book = front.get("method").map(String::from).unwrap_or_else(|| rel.replace(".exercises.md", ".pdf"));
            let book_title = title_of(&book);
            for e in files::parse_exercises(&text) {
                let loc = match e.bpm {
                    Some(b) => format!("{book_title} · p. {} · {b} bpm", e.page),
                    None => format!("{book_title} · p. {}", e.page),
                };
                out.push(entry(Kind::Exercise, &book, e.name.clone(), loc, Some(format!("p={}", e.page)), tags_for(&book), String::new()));
            }
        }
        METHODS => out.push(entry(Kind::Method, rel, title_of(rel), folder_of(rel), None, tags_for(rel), String::new())),
        AUDIO => out.push(entry(Kind::Audio, rel, title_of(rel), folder_of(rel), None, tags_for(rel), String::new())),
        VIDEOS => {
            if let Some(v) = files::parse_video(&read()?) {
                let channel = v.channel.clone().unwrap_or_else(|| "Video".into());
                let tags: Vec<String> = v.tags.iter().map(|t| files::normalize_tag(t)).collect();
                out.push(entry(Kind::Video, rel, v.title.clone(), format!("{VIDEOS} · {channel}"), None, tags.clone(), v.notes.clone()));
                for s in &v.segments {
                    let loc = format!("{} · {}–{}", v.title, files::format_time(s.start), files::format_time(s.end));
                    out.push(entry(Kind::Segment, rel, s.name.clone(), loc, Some(s.name.clone()), tags.clone(), String::new()));
                }
            }
        }
        PLAYLISTS => {
            let text = read()?;
            let (front, _) = files::split(&text);
            let (t, items) = files::parse_playlist(&text);
            let title = if t.is_empty() { title_of(rel) } else { t };
            let n = items.len();
            let loc = format!("{PLAYLISTS} · {n} video{}", if n == 1 { "" } else { "s" });
            out.push(entry(Kind::Playlist, rel, title, loc, None, front_tags(&front), String::new()));
        }
        ROUTINES => {
            let r = files::parse_routine(&title_of(rel), &read()?);
            let minutes: f64 = r.blocks.iter().map(|b| b.minutes).sum();
            let body = r.blocks.iter().map(|b| b.title.as_str()).collect::<Vec<_>>().join(" · ");
            let tags = r.tags.iter().map(|t| files::normalize_tag(t)).collect();
            out.push(entry(Kind::Routine, rel, r.title, format!("{} blocks · {} min", r.blocks.len(), minutes.round()), None, tags, body));
        }
        JOURNAL => {
            let text = read()?;
            let (front, body) = files::split(&text);
            let title = body.lines().find_map(|l| l.strip_prefix("# ")).map(|s| s.trim().to_string()).unwrap_or_else(|| title_of(rel));
            out.push(entry(Kind::Journal, rel, title, JOURNAL.into(), None, front_tags(&front), body.to_string()));
        }
        NOTES => {
            let text = read()?;
            let (front, body) = files::split(&text);
            out.push(entry(Kind::Note, rel, title_of(rel), NOTES.into(), None, front_tags(&front), body.to_string()));
        }
        _ => {}
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn put(root: &Path, rel: &str, text: &str) {
        let p = root.join(rel);
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(p, text).unwrap();
    }

    fn sample() -> (tempfile::TempDir, Library) {
        let dir = tempfile::tempdir().unwrap();
        let r = dir.path();
        put(r, "Tabs/Metal/Drift.gpx", "binary");
        put(r, "Tabs/Metal/.hidden.gpx", "x");
        put(r, "Tabs/readme.txt", "not a tab");
        put(r, "Methods/Speed Mechanics.pdf", "%PDF");
        put(r, "Videos/Sweep.md", "---\nurl: https://youtu.be/dQw4w9WgXcQ\ntitle: Sweep lesson\nchannel: Teacher\ntags: [sweep]\n---\n# Sweep lesson\n\n## Segments\n\n- Arpeggio run · 01:14.2–01:48.0 · 75%\n");
        put(r, "Playlists/Sweeps.md", "# Sweeps\n\n- [[Videos/Sweep.md]]\n");
        put(r, "Routines/Daily.md", "---\ntitle: Daily technique\ntags: [technique]\n---\n1. Warm-up · 10 min\n2. Spider · 15 min · [[Methods/Speed Mechanics.pdf#p=34]]\n");
        put(r, "Journal/2026-12-08.md", "---\ndate: 2026-12-08\n---\n# Journal · December 8, 2026\n\n- 18:00 · Drift · 20 min · 90 bpm · clean 3/5 · armonía difícil\n");
        put(r, "Notes/Drift.md", "Palm mute on the verse.");
        let lib = Library::in_memory(r).unwrap();
        (dir, lib)
    }

    fn titles(v: &[Item]) -> Vec<&str> { v.iter().map(|i| i.title.as_str()).collect() }

    #[test]
    fn scans_and_searches() {
        let (_d, mut lib) = sample();
        let s = lib.refresh().unwrap();
        assert_eq!(s.files, 7);
        assert_eq!(s.changed, 7);
        assert_eq!(s.need_chapters, ["Methods/Speed Mechanics.pdf"]);

        let tab = &lib.search("drif", 10).unwrap()[0];
        assert_eq!((tab.kind, tab.location.as_str()), (Kind::Tab, "Tabs · Metal"));
        // Diacritics are ignored.
        assert_eq!(lib.search("armonia", 10).unwrap()[0].kind, Kind::Journal);
        let seg = lib.search("arpeggio", 10).unwrap();
        assert_eq!(seg[0].kind, Kind::Segment);
        assert_eq!(seg[0].anchor.as_deref(), Some("Arpeggio run"));
        assert_eq!(seg[0].location, "Sweep lesson · 01:14.2–01:48.0");
        assert_eq!(titles(&lib.search("speed mech", 10).unwrap()), ["Speed Mechanics"]);
        assert_eq!(lib.list(Kind::Routine).unwrap()[0].location, "2 blocks · 25 min");
        assert_eq!(lib.list(Kind::Playlist).unwrap()[0].location, "Playlists · 1 video");
        assert!(lib.search("\"", 10).unwrap().is_empty());
        assert_eq!(lib.routine("Routines/Daily.md").unwrap().blocks[1].anchor.as_deref(), Some("p=34"));
    }

    #[test]
    fn audio_tracks_are_indexed_by_folder() {
        let (d, mut lib) = sample();
        put(d.path(), "Audio/Speed Mechanics/Track 01.mp3", "ID3");
        put(d.path(), "Audio/Speed Mechanics/cover.jpg", "jpeg");
        lib.refresh().unwrap();
        let a = lib.list(Kind::Audio).unwrap();
        assert_eq!(titles(&a), ["Track 01"]);
        assert_eq!(a[0].location, "Audio · Speed Mechanics");
        assert_eq!(lib.search("track 01", 10).unwrap()[0].kind, Kind::Audio);
    }

    #[test]
    fn refresh_is_incremental() {
        let (d, mut lib) = sample();
        lib.refresh().unwrap();
        let s = lib.refresh().unwrap();
        assert_eq!((s.changed, s.removed), (0, 0));
        fs::remove_file(d.path().join("Notes/Drift.md")).unwrap();
        put(d.path(), "Notes/Solo.md", "Bend to pitch.");
        let s = lib.refresh().unwrap();
        assert_eq!((s.changed, s.removed), (1, 1));
        assert!(lib.search("palm", 10).unwrap().is_empty());
        assert_eq!(titles(&lib.search("bend", 10).unwrap()), ["Solo"]);
    }

    #[test]
    fn tags_live_in_files() {
        let (d, mut lib) = sample();
        lib.refresh().unwrap();
        lib.set_tags("Tabs/Metal/Drift.gpx", &["Alternate Picking".into(), "metal".into()]).unwrap();
        lib.set_tags("Videos/Sweep.md", &["sweep".into(), "arpeggios".into()]).unwrap();
        let tags_md = fs::read_to_string(d.path().join(TAGS_FILE)).unwrap();
        assert!(tags_md.contains("- Tabs/Metal/Drift.gpx: alternate-picking, metal"));
        assert!(fs::read_to_string(d.path().join("Videos/Sweep.md")).unwrap().contains("tags: [sweep, arpeggios]"));
        assert_eq!(titles(&lib.tagged("Alternate picking").unwrap()), ["Drift"]);
        assert_eq!(lib.tags_of("Tabs/Metal/Drift.gpx").unwrap(), ["alternate-picking", "metal"]);
        assert_eq!(lib.tags_of("Videos/Sweep.md").unwrap(), ["sweep", "arpeggios"]);
        let all = lib.all_tags().unwrap();
        assert!(all.contains(&("sweep".to_string(), 1)));
        assert!(all.iter().any(|(t, _)| t == "technique"));
        assert_eq!(lib.search("alternate", 10).unwrap()[0].title, "Drift");
        // A tab edited elsewhere keeps its Tags.md tags after a rescan.
        put(d.path(), "Tabs/Metal/Drift.gpx", "binary, edited");
        lib.refresh().unwrap();
        assert_eq!(titles(&lib.tagged("metal").unwrap()), ["Drift"]);
    }

    #[test]
    fn chapters_and_exercises() {
        let (d, mut lib) = sample();
        lib.refresh().unwrap();
        let book = "Methods/Speed Mechanics.pdf";
        lib.set_chapters(book, &[("Economy of motion".into(), 12), ("Spider exercises".into(), 34)]).unwrap();
        assert!(lib.refresh().unwrap().need_chapters.is_empty());
        let ch = &lib.search("economy", 10).unwrap()[0];
        assert_eq!((ch.kind, ch.path.as_str(), ch.location.as_str(), ch.anchor.as_deref()), (Kind::Chapter, book, "Speed Mechanics · p. 12", Some("p=12")));
        lib.set_chapters(book, &[("Economy of motion".into(), 12)]).unwrap();
        assert!(lib.search("spider exercises", 10).unwrap().iter().all(|i| i.kind != Kind::Chapter));

        lib.add_exercise(book, &Exercise { page: 34, name: "Spider".into(), bpm: Some(120), crop: None }).unwrap();
        assert!(lib.add_exercise(book, &Exercise { page: 0, name: "x".into(), bpm: None, crop: None }).is_err());
        assert_eq!(lib.exercises(book).unwrap().len(), 1);
        assert!(d.path().join("Methods/Speed Mechanics.exercises.md").exists());
        let found = lib.search("spider", 10).unwrap();
        let ex = found.iter().find(|i| i.kind == Kind::Exercise).unwrap();
        assert_eq!((ex.path.as_str(), ex.location.as_str()), (book, "Speed Mechanics · p. 34 · 120 bpm"));
        // Replacing the PDF forgets its chapters until the app reads the outline again.
        put(d.path(), book, "%PDF-1.7 changed");
        assert_eq!(lib.refresh().unwrap().need_chapters, [book]);
    }

    #[test]
    fn videos_get_unique_files() {
        let (_d, mut lib) = sample();
        lib.refresh().unwrap();
        let v = Video {
            url: "https://youtu.be/aaaaaaaaaaa".into(),
            title: "Sweep: lesson/2".into(),
            channel: None,
            thumbnail: None,
            tags: vec![],
            segments: vec![],
            notes: String::new(),
        };
        let a = lib.save_video(None, &v).unwrap();
        let b = lib.save_video(None, &v).unwrap();
        assert_eq!(a, "Videos/Sweep lesson 2.md");
        assert_eq!(b, "Videos/Sweep lesson 2 2.md");
        let mut v2 = lib.video(&a).unwrap();
        v2.segments.push(Segment { name: "Intro".into(), start: 0.0, end: 12.5, speed: 0.5 });
        lib.save_video(Some(&a), &v2).unwrap();
        assert_eq!(lib.search("intro", 5).unwrap()[0].kind, Kind::Segment);
    }

    #[test]
    fn index_survives_reopen_and_root_change() {
        let (d, _) = sample();
        let idx_dir = tempfile::tempdir().unwrap();
        let idx = idx_dir.path().join("library.sqlite");
        let mut lib = Library::open(d.path(), &idx).unwrap();
        lib.refresh().unwrap();
        drop(lib);
        let mut lib = Library::open(d.path(), &idx).unwrap();
        assert_eq!(lib.refresh().unwrap().changed, 0);
        assert_eq!(lib.search("drift", 5).unwrap().len(), 3, "tab, journal line, note");
        drop(lib);
        let other = tempfile::tempdir().unwrap();
        let lib = Library::open(other.path(), &idx).unwrap();
        assert!(lib.search("drift", 5).unwrap().is_empty());
    }

    #[test]
    fn calibre_books_are_read_only_methods() {
        let (_d, mut lib) = sample();
        let cal = tempfile::tempdir().unwrap();
        calibre::tests::fake(cal.path());
        let before = fs::read_dir(cal.path()).unwrap().count();
        let s = lib.set_calibre(Some(&cal.path().to_string_lossy()), &["Guitarra".to_string()]).unwrap();
        assert_eq!((s.calibre_books, s.calibre_error.clone()), (2, None));
        let pdf = cal.path().join("Troy Teacher/Speed Drills (1)/Speed Drills - Troy Teacher.pdf").to_string_lossy().into_owned();
        assert!(s.need_chapters.contains(&pdf));

        let found = lib.search("teacher", 10).unwrap();
        assert_eq!(found[0].title, "Speed Drills");
        assert_eq!(found[0].location, "Calibre · Troy Teacher");
        assert_eq!(found[0].tags, ["guitarra", "técnica"]);
        assert_eq!(lib.tagged("técnica").unwrap()[0].path, pdf);

        lib.set_chapters(&pdf, &[("Alternate picking".into(), 12)]).unwrap();
        assert_eq!(lib.search("alternate", 5).unwrap()[0].location, "Speed Drills · p. 12");
        lib.add_exercise(&pdf, &Exercise { page: 12, name: "Gallop".into(), bpm: Some(140), crop: None }).unwrap();
        assert!(lib.root().join("Methods/Calibre/Speed Drills - Troy Teacher.exercises.md").is_file());
        assert_eq!(lib.exercises(&pdf).unwrap()[0].name, "Gallop");
        let ex = lib.search("gallop", 5).unwrap();
        assert_eq!((ex[0].kind, ex[0].path.as_str()), (Kind::Exercise, pdf.as_str()));
        // Nothing was written into the Calibre folder.
        assert_eq!(fs::read_dir(cal.path()).unwrap().count(), before);

        let s = lib.set_calibre(None, &[]).unwrap();
        assert_eq!(s.calibre_books, 0);
        assert!(lib.search("teacher", 10).unwrap().is_empty());
    }

    #[test]
    fn technique_map_tags_chapters() {
        let (_d, mut lib) = sample();
        lib.refresh().unwrap();
        lib.set_chapters("Methods/Speed Mechanics.pdf", &[("Sweep\r Picking".into(), 49), ("12".into(), 50), ("Building Speed".into(), 40)]).unwrap();
        // Line breaks are squashed and bare page numbers dropped.
        assert_eq!(titles(&lib.search("picking", 5).unwrap()), ["Sweep Picking"]);
        assert!(lib.search("12", 5).unwrap().iter().all(|i| i.kind != Kind::Chapter));

        assert_eq!(lib.draft_techniques().unwrap(), "Techniques.md");
        let text = fs::read_to_string(lib.root().join("Techniques.md")).unwrap();
        assert!(text.contains("## Sweep picking\n\n- [[Methods/Speed Mechanics.pdf#p=49|Speed Mechanics › Sweep Picking]]"), "{text}");
        let sweep = lib.tagged("#sweep-picking").unwrap();
        assert_eq!((sweep.len(), sweep[0].kind, sweep[0].anchor.as_deref()), (1, Kind::Chapter, Some("p=49")));
        assert!(lib.all_tags().unwrap().contains(&("speed-and-stamina".to_string(), 1)));
        assert!(matches!(lib.draft_techniques(), Err(Error::Invalid(_))));

        // The user's edits win: a whole book under a new heading.
        put(lib.root(), "Techniques.md", "## Tremolo\n- [[Methods/Speed Mechanics.pdf]]\n");
        lib.refresh().unwrap();
        assert!(lib.tagged("sweep-picking").unwrap().is_empty());
        assert_eq!(lib.tagged("tremolo").unwrap()[0].kind, Kind::Method);
    }

    #[test]
    fn lilypond_exercises_are_tabs_with_their_title() {
        let (_d, mut lib) = sample();
        put(lib.root(), "Tabs/Exercises/L4-01-triad-pair-cascades.ly", "\\version \"2.24.0\"\n\\header { title = \"Triad pair cascades\" }\n{ c'4 d' e' f' }\n");
        lib.refresh().unwrap();
        let hits = lib.search("cascades", 5).unwrap();
        assert_eq!((hits[0].kind, hits[0].title.as_str(), hits[0].path.as_str()), (Kind::Tab, "Triad pair cascades", "Tabs/Exercises/L4-01-triad-pair-cascades.ly"));
    }
}
