//! Swift-facing API. Records and enums in and out; objects: `TabDocument` (song, time map, layout,
//! cursor), `Player` (the song) and `MetronomeEngine` (Polymeter's metronome). Both audio clients share
//! one output stream owned by a control thread (`host`), because CoreAudio streams are not `Send`. Swift never sees the music model.

uniffi::setup_scaffolding!();

mod host;
mod library;
mod metronome;
mod player;
mod practice;
pub use metronome::*;
pub use player::*;
pub use practice::*;

use std::sync::{Arc, Mutex};

use gp_format::Song;
use score_layout as sl;
use tab_timing::TimeMap;

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum HubError {
    #[error("{message}")]
    File { message: String },
    #[error("{message}")]
    Audio { message: String },
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct TrackInfo {
    /// The track's name, or its instrument when the file leaves it unnamed.
    pub name: String,
    /// The instrument the file names ("Drums", "Electric Bass"…), or the GM sound's family.
    pub instrument: String,
    pub drums: bool,
    pub strings: u32,
    /// Lowest string first, e.g. ["E", "A", "D", "G", "B", "E"].
    pub tuning: Vec<String>,
    /// The same strings as MIDI notes, lowest first (the tuner offers them as "the tab's tuning").
    pub tuning_midi: Vec<u8>,
    pub capo: u32,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct SongInfo {
    pub title: String,
    pub artist: String,
    pub album: String,
    pub tabber: String,
    pub tracks: Vec<TrackInfo>,
    pub bar_count: u32,
    pub tempo_bpm: f64,
    pub warnings: Vec<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ViewKind { Tab, TabRhythm }

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum LayoutMode { Page, Line }

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum Role { Ink, Muted, Staff, Accent { index: u8 } }

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum Anchor { Center, Left, Right }

#[derive(Debug, Clone, PartialEq, uniffi::Enum)]
pub enum Prim {
    Line { x1: f32, y1: f32, x2: f32, y2: f32, width: f32, role: Role, dashed: bool },
    Rect { x: f32, y: f32, w: f32, h: f32, role: Role },
    Circle { x: f32, y: f32, r: f32, role: Role },
    Notehead { x: f32, y: f32, w: f32, cross: bool, open: bool, role: Role },
    Curve { x1: f32, y1: f32, cx1: f32, cy1: f32, cx2: f32, cy2: f32, x2: f32, y2: f32, width: f32, role: Role },
    Text { x: f32, y: f32, text: String, size: f32, bold: bool, anchor: Anchor, role: Role, knockout: bool },
    Glyph { x: f32, y: f32, smufl: u32, fallback: u32, size: f32, role: Role },
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct SystemInfo {
    pub x: f32,
    pub width: f32,
    pub top: f32,
    pub bottom: f32,
    pub staff_top: f32,
    pub staff_bottom: f32,
    pub first_bar: u32,
    pub end_bar: u32,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct LayoutInfo {
    pub width: f32,
    pub height: f32,
    pub systems: Vec<SystemInfo>,
}

#[derive(Debug, Clone, Copy, uniffi::Record)]
pub struct CursorInfo {
    pub system: u32,
    pub x: f32,
    pub band_x: f32,
    pub band_w: f32,
    pub top: f32,
    pub bottom: f32,
    /// 1-based score bar and pulse.
    pub bar: u32,
    pub pulse: u32,
}

/// What `layout` was last asked for, so the cursor uses the same geometry.
struct Laid { layout: sl::Layout }

struct DocState {
    speed: f64,
    map: TimeMap,
    laid: Option<Laid>,
}

#[derive(uniffi::Object)]
pub struct TabDocument {
    pub(crate) song: Song,
    state: Mutex<DocState>,
}

fn role(r: sl::Role) -> Role {
    match r { sl::Role::Ink => Role::Ink, sl::Role::Muted => Role::Muted, sl::Role::Staff => Role::Staff, sl::Role::Accent(i) => Role::Accent { index: i } }
}

fn prim(p: &sl::Prim) -> Prim {
    match p.clone() {
        sl::Prim::Line { x1, y1, x2, y2, width, role: r, dashed } => Prim::Line { x1, y1, x2, y2, width, role: role(r), dashed },
        sl::Prim::Rect { x, y, w, h, role: r } => Prim::Rect { x, y, w, h, role: role(r) },
        sl::Prim::Circle { x, y, r: rad, role: r } => Prim::Circle { x, y, r: rad, role: role(r) },
        sl::Prim::Notehead { x, y, w, cross, open, role: r } => Prim::Notehead { x, y, w, cross, open, role: role(r) },
        sl::Prim::Curve { x1, y1, cx1, cy1, cx2, cy2, x2, y2, width, role: r } => Prim::Curve { x1, y1, cx1, cy1, cx2, cy2, x2, y2, width, role: role(r) },
        sl::Prim::Text { x, y, text, size, bold, anchor, role: r, knockout } => Prim::Text {
            x, y, text, size, bold,
            anchor: match anchor { sl::Anchor::Center => Anchor::Center, sl::Anchor::Left => Anchor::Left, sl::Anchor::Right => Anchor::Right },
            role: role(r), knockout,
        },
        sl::Prim::Glyph { x, y, smufl, fallback, size, role: r } => Prim::Glyph { x, y, smufl, fallback, size, role: role(r) },
    }
}

/// Tempo map at a playback speed (0.5–1.25 of the written tempo).
pub(crate) fn map_at(song: &Song, speed: f64) -> TimeMap {
    if (speed - 1.0).abs() < 1e-9 {
        return TimeMap::new(song);
    }
    let mut s = Song { master_bars: song.master_bars.clone(), tempos: song.tempos.clone(), ..Default::default() };
    for t in &mut s.tempos {
        t.bpm *= speed;
    }
    TimeMap::new(&s)
}

#[uniffi::export]
impl TabDocument {
    #[uniffi::constructor]
    pub fn open(path: String) -> Result<Arc<TabDocument>, HubError> {
        let song = gp_format::open(std::path::Path::new(&path)).map_err(|e| HubError::File { message: e.to_string() })?;
        if song.tracks.is_empty() || song.master_bars.is_empty() {
            return Err(HubError::File { message: "the file has no tracks or bars".into() });
        }
        let map = TimeMap::new(&song);
        Ok(Arc::new(TabDocument { song, state: Mutex::new(DocState { speed: 1.0, map, laid: None }) }))
    }

    pub fn info(&self) -> SongInfo {
        const N: [&str; 12] = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"];
        let s = &self.song;
        SongInfo {
            title: s.meta.title.clone(),
            artist: s.meta.artist.clone(),
            album: s.meta.album.clone(),
            tabber: s.meta.tabber.clone(),
            tracks: s
                .tracks
                .iter()
                .map(|t| TrackInfo {
                    name: t.label(),
                    instrument: if t.instrument.trim().is_empty() { gm_family(t.program, t.percussion).into() } else { t.instrument.trim().into() },
                    drums: t.percussion,
                    strings: t.tuning.len() as u32,
                    tuning: t.tuning.iter().map(|&p| N[p as usize % 12].to_string()).collect(),
                    tuning_midi: t.tuning.iter().map(|&p| p as u8).collect(),
                    capo: t.capo as u32,
                })
                .collect(),
            bar_count: s.master_bars.len() as u32,
            tempo_bpm: s.tempos[0].bpm,
            warnings: s.warnings.clone(),
        }
    }

    /// Lay out `track` (0-based). The cursor uses the latest layout.
    pub fn layout(&self, track: u32, view: ViewKind, mode: LayoutMode, width: f32, zoom: f32) -> LayoutInfo {
        self.layout_tracks(vec![track], view, mode, width, zoom)
    }

    /// Lay out several tracks (0-based) stacked in one score, in the order given.
    pub fn layout_tracks(&self, tracks: Vec<u32>, view: ViewKind, mode: LayoutMode, width: f32, zoom: f32) -> LayoutInfo {
        let n = self.song.tracks.len();
        let tracks: Vec<usize> = tracks.into_iter().map(|t| t as usize).filter(|&t| t < n).collect();
        let opts = sl::Options {
            view: match view { ViewKind::Tab => sl::View::Tab, ViewKind::TabRhythm => sl::View::TabRhythm },
            mode: match mode { LayoutMode::Page => sl::Mode::Page, LayoutMode::Line => sl::Mode::Line },
            width,
            zoom,
        };
        let layout = sl::layout_tracks(&self.song, &tracks, &opts);
        let info = LayoutInfo {
            width: layout.width,
            height: layout.height,
            systems: layout
                .systems
                .iter()
                .map(|s| SystemInfo {
                    x: s.x, width: s.width, top: s.top, bottom: s.bottom, staff_top: s.staff_top,
                    staff_bottom: s.staff_bottom, first_bar: s.first_bar as u32, end_bar: s.end_bar as u32,
                })
                .collect(),
        };
        self.state.lock().unwrap().laid = Some(Laid { layout });
        info
    }

    /// Primitives of one system of the latest layout (Swift asks only for visible ones).
    pub fn prims(&self, system: u32) -> Vec<Prim> {
        let st = self.state.lock().unwrap();
        st.laid.as_ref().and_then(|l| l.layout.systems.get(system as usize)).map(|s| s.prims.iter().map(prim).collect()).unwrap_or_default()
    }

    /// Song length in seconds at the current speed.
    pub fn duration(&self) -> f64 { self.state.lock().unwrap().map.total_secs }

    pub fn speed(&self) -> f64 { self.state.lock().unwrap().speed }

    /// Change the playback speed of the time map (the `Player` reloads its score after this).
    pub fn set_speed(&self, speed: f64) {
        let speed = speed.clamp(0.25, 2.0);
        let mut st = self.state.lock().unwrap();
        st.map = map_at(&self.song, speed);
        st.speed = speed;
    }

    /// Cursor geometry for a playback time (seconds at the current speed).
    pub fn cursor_at(&self, seconds: f64) -> Option<CursorInfo> {
        let st = self.state.lock().unwrap();
        let (pi, tick) = st.map.locate(seconds.max(0.0));
        let pb = st.map.bars.get(pi)?;
        let l = &st.laid.as_ref()?.layout;
        let c = sl::cursor_at(&self.song, l, pb.master, tick)?;
        Some(CursorInfo { system: c.system as u32, x: c.x, band_x: c.band_x, band_w: c.band_w, top: c.top, bottom: c.bottom, bar: pb.master as u32 + 1, pulse: c.pulse })
    }

    /// Seconds where score bar `bar` (1-based) is first played, if it is.
    pub fn bar_start(&self, bar: u32) -> Option<f64> {
        let st = self.state.lock().unwrap();
        st.map.bars.iter().find(|b| b.master + 1 == bar as usize).map(|b| b.start_sec)
    }

    /// [start, end) in seconds of the played bar sounding at `seconds` (for loop marks).
    pub fn bar_bounds_at(&self, seconds: f64) -> Vec<f64> {
        let st = self.state.lock().unwrap();
        let (pi, _) = st.map.locate(seconds.max(0.0));
        st.map.bars.get(pi).map(|b| vec![b.start_sec, b.start_sec + b.secs]).unwrap_or_default()
    }

    /// Number of bars as played (repeats unrolled).
    pub fn played_bar_count(&self) -> u32 { self.state.lock().unwrap().map.bars.len() as u32 }

    /// Seconds of the first played occurrence of the bar at a document point (for click-to-seek).
    pub fn seconds_at_point(&self, x: f32, y: f32) -> Option<f64> {
        let st = self.state.lock().unwrap();
        let l = &st.laid.as_ref()?.layout;
        let sys = l.systems.iter().position(|s| y >= s.top - 10.0 && y <= s.bottom + 10.0)?;
        let col = l.columns.iter().filter(|c| c.system == sys).min_by(|a, b| {
            let da = (a.x + a.width / 2.0 - x).abs();
            let db = (b.x + b.width / 2.0 - x).abs();
            da.partial_cmp(&db).unwrap()
        })?;
        let pi = st.map.bars.iter().position(|b| b.master == col.bar)?;
        Some(st.map.seconds_at(pi, col.tick))
    }
}

/// A General MIDI program's family, for tracks whose file names no instrument (GP6).
fn gm_family(program: u8, drums: bool) -> &'static str {
    if drums {
        return "Drums";
    }
    const F: [&str; 16] = [
        "Piano", "Chromatic percussion", "Organ", "Guitar", "Bass", "Strings", "Ensemble", "Brass",
        "Reed", "Pipe", "Synth lead", "Synth pad", "Synth effects", "Ethnic", "Percussive", "Sound effects",
    ];
    F[(program as usize / 8).min(15)]
}
