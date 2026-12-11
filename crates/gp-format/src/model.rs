//! Stringed Hands's own song model. Format-independent.

/// Ticks per quarter note.
pub const TPQ: u32 = 960;

#[derive(Debug, Clone, Default)]
pub struct Song {
    pub meta: Meta,
    pub tracks: Vec<Track>,
    pub master_bars: Vec<MasterBar>,
    /// Tempo automation, sorted by (bar, position).
    pub tempos: Vec<TempoChange>,
    /// Things the parser ignored or repaired. Never fatal.
    pub warnings: Vec<String>,
}

#[derive(Debug, Clone, Default)]
pub struct Meta {
    pub title: String,
    pub artist: String,
    pub album: String,
    pub tabber: String,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TempoChange {
    pub bar: usize,
    /// Fraction of the bar, 0.0..1.0.
    pub position: f64,
    /// Quarter notes per minute.
    pub bpm: f64,
    /// Ramp linearly from this point to the next change.
    pub linear: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Target { Segno, SegnoSegno, Coda, DoubleCoda, Fine }

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Jump {
    DaCapo, DaCapoAlCoda, DaCapoAlDoubleCoda, DaCapoAlFine,
    DaSegno, DaSegnoAlCoda, DaSegnoAlDoubleCoda, DaSegnoAlFine,
    DaSegnoSegno, DaSegnoSegnoAlCoda, DaSegnoSegnoAlDoubleCoda, DaSegnoSegnoAlFine,
    DaCoda, DaDoubleCoda,
}

#[derive(Debug, Clone, Default)]
pub struct MasterBar {
    pub time_sig: (u8, u8),
    /// Sharps (+) or flats (−).
    pub key: i8,
    pub repeat_start: bool,
    /// Total number of times the repeated section is played (2 = play twice). `None`: no repeat end.
    pub repeat_end: Option<u8>,
    /// 1-based alternate ending numbers this bar belongs to.
    pub alt_endings: Vec<u8>,
    pub section: Option<String>,
    pub targets: Vec<Target>,
    pub jumps: Vec<Jump>,
}

impl MasterBar {
    pub fn ticks(&self) -> u32 {
        let (n, d) = self.time_sig;
        n as u32 * TPQ * 4 / d.max(1) as u32
    }
}

#[derive(Debug, Clone, Default)]
pub struct Track {
    pub name: String,
    /// The instrument the file names (GP7 "Drums", "Electric Bass"…); may be empty.
    pub instrument: String,
    pub short_name: String,
    /// MIDI pitch per string, lowest string first (string index 0).
    pub tuning: Vec<u8>,
    pub capo: u8,
    /// Written-to-sounding transposition in semitones (guitar: −12).
    pub transpose: i8,
    pub program: u8,
    pub channel: u8,
    pub percussion: bool,
    /// One per master bar.
    pub bars: Vec<Bar>,
}

#[derive(Debug, Clone, Default)]
pub struct Bar {
    pub voices: Vec<Voice>,
}

#[derive(Debug, Clone, Default)]
pub struct Voice {
    pub beats: Vec<Beat>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NoteValue { Whole, Half, Quarter, Eighth, N16, N32, N64, N128 }

impl NoteValue {
    pub fn ticks(self) -> u32 {
        let w = TPQ * 4;
        match self {
            NoteValue::Whole => w, NoteValue::Half => w / 2, NoteValue::Quarter => w / 4,
            NoteValue::Eighth => w / 8, NoteValue::N16 => w / 16, NoteValue::N32 => w / 32,
            NoteValue::N64 => w / 64, NoteValue::N128 => w / 128,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Duration {
    pub value: NoteValue,
    pub dots: u8,
    /// (num, den): `num` notes in the time of `den`. (1, 1) when none.
    pub tuplet: (u8, u8),
}

impl Duration {
    pub fn ticks(&self) -> u32 {
        let base = self.value.ticks();
        let dotted = match self.dots { 0 => base, 1 => base * 3 / 2, _ => base * 7 / 4 };
        let (n, d) = (self.tuplet.0.max(1) as u32, self.tuplet.1.max(1) as u32);
        dotted * d / n
    }
}

#[derive(Debug, Clone)]
pub struct Beat {
    pub duration: Duration,
    /// Empty = rest.
    pub notes: Vec<Note>,
    pub grace: bool,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct Note {
    /// 0 = lowest string.
    pub string: u8,
    pub fret: u8,
    /// Continues the previous note (do not re-attack).
    pub tie_destination: bool,
    pub effects: NoteEffects,
    /// Sounding MIDI pitch when the file states it (GP7 pitched notes, drum hits). Wins over string + fret.
    pub midi: Option<u8>,
    /// Drum hits: position on the five-line staff (0 = top line, 8 = bottom line, odd = spaces).
    pub drum: Option<DrumHead>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DrumHead {
    pub staff_line: i8,
    /// Cymbals and hi-hat: an X instead of a filled head.
    pub cross: bool,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct NoteEffects {
    pub hammer_origin: bool,
    pub hammer_destination: bool,
    /// GPIF slide flags (bitmask). 0 = none.
    pub slide: u8,
    pub bend: Option<Bend>,
    pub palm_mute: bool,
    pub dead: bool,
    pub let_ring: bool,
    pub vibrato: bool,
    pub harmonic: bool,
    pub tapped: bool,
    pub accent: bool,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Bend {
    /// Pitch offsets in semitones.
    pub origin: f32,
    pub middle: f32,
    pub destination: f32,
}

impl Track {
    /// What to call the track: its name, or its instrument when the name is empty or just "Track".
    pub fn label(&self) -> String {
        let n = self.name.trim();
        if !n.is_empty() && !n.eq_ignore_ascii_case("track") {
            return n.to_string();
        }
        let i = self.instrument.trim();
        if !i.is_empty() { i.to_string() } else if self.percussion { "Drums".into() } else { "Track".into() }
    }

    /// Sounding MIDI pitch of a note on this track.
    pub fn pitch(&self, n: &Note) -> Option<u8> {
        if let Some(m) = n.midi {
            return Some(m.min(127));
        }
        let open = *self.tuning.get(n.string as usize)?;
        Some(open.saturating_add(self.capo).saturating_add(n.fret).min(127))
    }
}

impl Song {
    pub fn bar_count(&self) -> usize { self.master_bars.len() }
}
