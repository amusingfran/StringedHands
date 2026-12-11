//! The library index for Swift: scan, ⌘K search, lists, tags, method chapters and exercises,
//! videos with segments, routines and playlists. Paths are relative to the data folder.

use std::sync::{Arc, Mutex};

use library as lb;

use crate::HubError;

fn err(e: lb::Error) -> HubError { HubError::File { message: e.to_string() } }

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum ItemKind {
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

impl From<lb::Kind> for ItemKind {
    fn from(k: lb::Kind) -> Self {
        match k {
            lb::Kind::Tab => ItemKind::Tab,
            lb::Kind::Method => ItemKind::Method,
            lb::Kind::Chapter => ItemKind::Chapter,
            lb::Kind::Exercise => ItemKind::Exercise,
            lb::Kind::Video => ItemKind::Video,
            lb::Kind::Segment => ItemKind::Segment,
            lb::Kind::Playlist => ItemKind::Playlist,
            lb::Kind::Routine => ItemKind::Routine,
            lb::Kind::Journal => ItemKind::Journal,
            lb::Kind::Note => ItemKind::Note,
            lb::Kind::Audio => ItemKind::Audio,
        }
    }
}

impl From<ItemKind> for lb::Kind {
    fn from(k: ItemKind) -> Self {
        match k {
            ItemKind::Tab => lb::Kind::Tab,
            ItemKind::Method => lb::Kind::Method,
            ItemKind::Chapter => lb::Kind::Chapter,
            ItemKind::Exercise => lb::Kind::Exercise,
            ItemKind::Video => lb::Kind::Video,
            ItemKind::Segment => lb::Kind::Segment,
            ItemKind::Playlist => lb::Kind::Playlist,
            ItemKind::Routine => lb::Kind::Routine,
            ItemKind::Journal => lb::Kind::Journal,
            ItemKind::Note => lb::Kind::Note,
            ItemKind::Audio => lb::Kind::Audio,
        }
    }
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct LibraryItem {
    pub kind: ItemKind,
    pub path: String,
    pub title: String,
    pub location: String,
    pub anchor: Option<String>,
    pub tags: Vec<String>,
}

impl From<lb::Item> for LibraryItem {
    fn from(i: lb::Item) -> Self {
        LibraryItem { kind: i.kind.into(), path: i.path, title: i.title, location: i.location, anchor: i.anchor, tags: i.tags }
    }
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ScanResult {
    pub files: u32,
    pub changed: u32,
    pub removed: u32,
    pub need_chapters: Vec<String>,
    pub calibre_books: u32,
    pub calibre_error: Option<String>,
}

fn to_scan(s: lb::ScanStats) -> ScanResult {
    ScanResult {
        files: s.files,
        changed: s.changed,
        removed: s.removed,
        need_chapters: s.need_chapters,
        calibre_books: s.calibre_books,
        calibre_error: s.calibre_error,
    }
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct CalibreSettings {
    /// Absolute path of the Calibre library, or None when not used.
    pub root: Option<String>,
    /// Calibre tags that select practice books; empty means every book.
    pub tags: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct EpubTocEntry {
    pub title: String,
    pub href: String,
    pub depth: u32,
    /// 0-based index in the spine.
    pub section: u32,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct EpubResource {
    pub data: Vec<u8>,
    pub mime: String,
}

/// One open EPUB. Sections and images are read from the zip when the web view asks for them.
#[derive(uniffi::Object)]
pub struct EpubBook {
    b: Mutex<lb::epub::Epub>,
}

#[uniffi::export]
impl EpubBook {
    #[uniffi::constructor]
    pub fn open(path: String) -> Result<Arc<EpubBook>, HubError> {
        let b = lb::epub::Epub::open(std::path::Path::new(&path)).map_err(err)?;
        Ok(Arc::new(EpubBook { b: Mutex::new(b) }))
    }

    pub fn title(&self) -> String { self.b.lock().unwrap().title.clone() }
    pub fn author(&self) -> String { self.b.lock().unwrap().author.clone() }
    /// Zip paths of the reading order.
    pub fn spine(&self) -> Vec<String> { self.b.lock().unwrap().spine.clone() }
    pub fn toc(&self) -> Vec<EpubTocEntry> {
        self.b
            .lock()
            .unwrap()
            .toc
            .iter()
            .map(|e| EpubTocEntry { title: e.title.clone(), href: e.href.clone(), depth: e.depth, section: e.section })
            .collect()
    }
    pub fn resource(&self, path: String) -> Option<EpubResource> {
        self.b.lock().unwrap().resource(&path).map(|(data, mime)| EpubResource { data, mime })
    }
    pub fn cover(&self) -> Option<EpubResource> {
        let mut b = self.b.lock().unwrap();
        let c = b.cover.clone()?;
        b.resource(&c).map(|(data, mime)| EpubResource { data, mime })
    }
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct TagCount {
    pub tag: String,
    pub count: u32,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct Chapter {
    pub title: String,
    pub page: u32,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MethodExercise {
    pub page: u32,
    pub name: String,
    pub bpm: Option<u32>,
    pub crop_top: Option<f64>,
    pub crop_bottom: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct VideoSegment {
    pub name: String,
    pub start: f64,
    pub end: f64,
    pub speed: f64,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct VideoFile {
    pub url: String,
    pub title: String,
    pub channel: Option<String>,
    pub thumbnail: Option<String>,
    pub tags: Vec<String>,
    pub segments: Vec<VideoSegment>,
    pub notes: String,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct RoutineStep {
    pub title: String,
    pub minutes: f64,
    pub resource: Option<String>,
    pub anchor: Option<String>,
    pub bpm: Option<u32>,
    pub bar_from: Option<u32>,
    pub bar_to: Option<u32>,
    pub note: Option<String>,
    /// Second link (a tab beside the method): the block opens both in split view.
    pub companion: Option<String>,
    pub companion_anchor: Option<String>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct RoutinePlan {
    pub title: String,
    pub tags: Vec<String>,
    pub blocks: Vec<RoutineStep>,
    pub problems: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct Playlist {
    pub title: String,
    pub items: Vec<String>,
}

fn to_video(v: lb::Video) -> VideoFile {
    VideoFile {
        url: v.url,
        title: v.title,
        channel: v.channel,
        thumbnail: v.thumbnail,
        tags: v.tags,
        segments: v.segments.into_iter().map(|s| VideoSegment { name: s.name, start: s.start, end: s.end, speed: s.speed }).collect(),
        notes: v.notes,
    }
}

fn from_video(v: VideoFile) -> lb::Video {
    lb::Video {
        url: v.url,
        title: v.title,
        channel: v.channel,
        thumbnail: v.thumbnail,
        tags: v.tags,
        segments: v.segments.into_iter().map(|s| lb::Segment { name: s.name, start: s.start, end: s.end, speed: s.speed.clamp(0.25, 2.0) }).collect(),
        notes: v.notes,
    }
}

fn to_routine(r: lb::Routine) -> RoutinePlan {
    RoutinePlan {
        title: r.title,
        tags: r.tags,
        blocks: r
            .blocks
            .into_iter()
            .map(|b| RoutineStep {
                title: b.title,
                minutes: b.minutes,
                resource: b.resource,
                anchor: b.anchor,
                bpm: b.bpm,
                bar_from: b.bars.map(|b| b.0),
                bar_to: b.bars.map(|b| b.1),
                note: b.note,
                companion: b.companion,
                companion_anchor: b.companion_anchor,
            })
            .collect(),
        problems: r.problems,
    }
}

/// The library index. One per data folder; the index file lives in Application Support.
#[derive(uniffi::Object)]
pub struct LibraryStore {
    l: Mutex<lb::Library>,
}

#[uniffi::export]
impl LibraryStore {
    #[uniffi::constructor]
    pub fn open(root: String, index_path: String) -> Result<Arc<LibraryStore>, HubError> {
        let l = lb::Library::open(root, std::path::Path::new(&index_path)).map_err(err)?;
        Ok(Arc::new(LibraryStore { l: Mutex::new(l) }))
    }

    pub fn refresh(&self) -> Result<ScanResult, HubError> {
        Ok(to_scan(self.l.lock().unwrap().refresh().map_err(err)?))
    }

    /// Write a first Techniques.md from the books' contents (never replaces one). Returns its path.
    pub fn draft_techniques(&self) -> Result<String, HubError> { self.l.lock().unwrap().draft_techniques().map_err(err) }

    pub fn calibre(&self) -> Result<CalibreSettings, HubError> {
        let (root, tags) = self.l.lock().unwrap().calibre().map_err(err)?;
        Ok(CalibreSettings { root, tags })
    }

    pub fn set_calibre(&self, settings: CalibreSettings) -> Result<ScanResult, HubError> {
        Ok(to_scan(self.l.lock().unwrap().set_calibre(settings.root.as_deref(), &settings.tags).map_err(err)?))
    }

    pub fn search(&self, query: String, limit: u32) -> Result<Vec<LibraryItem>, HubError> {
        Ok(self.l.lock().unwrap().search(&query, limit).map_err(err)?.into_iter().map(Into::into).collect())
    }

    pub fn list(&self, kind: ItemKind) -> Result<Vec<LibraryItem>, HubError> {
        Ok(self.l.lock().unwrap().list(kind.into()).map_err(err)?.into_iter().map(Into::into).collect())
    }

    pub fn tagged(&self, tag: String) -> Result<Vec<LibraryItem>, HubError> {
        Ok(self.l.lock().unwrap().tagged(&tag).map_err(err)?.into_iter().map(Into::into).collect())
    }

    pub fn all_tags(&self) -> Result<Vec<TagCount>, HubError> {
        Ok(self.l.lock().unwrap().all_tags().map_err(err)?.into_iter().map(|(tag, count)| TagCount { tag, count }).collect())
    }

    pub fn tags_of(&self, path: String) -> Result<Vec<String>, HubError> { self.l.lock().unwrap().tags_of(&path).map_err(err) }

    pub fn set_tags(&self, path: String, tags: Vec<String>) -> Result<(), HubError> {
        self.l.lock().unwrap().set_tags(&path, &tags).map_err(err)
    }

    pub fn set_chapters(&self, method: String, chapters: Vec<Chapter>) -> Result<(), HubError> {
        let c: Vec<(String, u32)> = chapters.into_iter().map(|c| (c.title, c.page)).collect();
        self.l.lock().unwrap().set_chapters(&method, &c).map_err(err)
    }

    pub fn exercises(&self, method: String) -> Result<Vec<MethodExercise>, HubError> {
        Ok(self
            .l
            .lock()
            .unwrap()
            .exercises(&method)
            .map_err(err)?
            .into_iter()
            .map(|e| MethodExercise { page: e.page, name: e.name, bpm: e.bpm, crop_top: e.crop.map(|c| c.0), crop_bottom: e.crop.map(|c| c.1) })
            .collect())
    }

    pub fn add_exercise(&self, method: String, exercise: MethodExercise) -> Result<(), HubError> {
        let crop = match (exercise.crop_top, exercise.crop_bottom) {
            (Some(a), Some(b)) if b > a => Some((a.clamp(0.0, 1.0), b.clamp(0.0, 1.0))),
            _ => None,
        };
        let e = lb::Exercise { page: exercise.page, name: exercise.name, bpm: exercise.bpm, crop };
        self.l.lock().unwrap().add_exercise(&method, &e).map_err(err)
    }

    pub fn video(&self, path: String) -> Result<VideoFile, HubError> { Ok(to_video(self.l.lock().unwrap().video(&path).map_err(err)?)) }

    /// Saves to `path`, or to a new file named after the title when `path` is nil. Returns the path.
    pub fn save_video(&self, path: Option<String>, video: VideoFile) -> Result<String, HubError> {
        self.l.lock().unwrap().save_video(path.as_deref(), &from_video(video)).map_err(err)
    }

    pub fn routine(&self, path: String) -> Result<RoutinePlan, HubError> {
        Ok(to_routine(self.l.lock().unwrap().routine(&path).map_err(err)?))
    }

    pub fn playlist(&self, path: String) -> Result<Playlist, HubError> {
        let (title, items) = self.l.lock().unwrap().playlist(&path).map_err(err)?;
        Ok(Playlist { title, items })
    }
}

/// Parse routine text without a file (previews, the quick-routine sheet).
#[uniffi::export]
pub fn parse_routine_text(name: String, text: String) -> RoutinePlan { to_routine(lb::files::parse_routine(&name, &text)) }

#[uniffi::export]
pub fn youtube_id(url: String) -> Option<String> { lb::files::youtube_id(&url) }

#[uniffi::export]
pub fn format_video_time(seconds: f64) -> String { lb::files::format_time(seconds) }

#[uniffi::export]
pub fn parse_video_time(text: String) -> Option<f64> { lb::files::parse_time(&text) }

/// What importing a practice pack did (see `library::packs`).
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct PackImport {
    pub title: String,
    pub author: Option<String>,
    pub copied: Vec<String>,
    pub skipped: Vec<String>,
    /// Resources the pack's routines link to that the library does not have (a book to bring).
    pub missing: Vec<String>,
}

/// Copy the practice pack at `folder` into the data folder `root`. Never overwrites.
#[uniffi::export]
pub fn import_practice_pack(folder: String, root: String) -> Result<PackImport, HubError> {
    let r = lb::packs::import_pack(std::path::Path::new(&folder), std::path::Path::new(&root))
        .map_err(|e| HubError::File { message: e.to_string() })?;
    Ok(PackImport { title: r.info.title, author: r.info.author, copied: r.copied, skipped: r.skipped, missing: r.missing })
}
