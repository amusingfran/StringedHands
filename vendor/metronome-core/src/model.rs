//! Musical data model: what the user programs.
//!
//! A `Program` is a list of `Section`s played in order (optionally looping as
//! a whole). A `Section` has a tempo (constant or a linear ramp), a length in
//! quarter-note beats, a repeat count and any number of `Layer`s that run
//! simultaneously. A `Layer` places `pulses` evenly spaced pulses across
//! `span` beats, each optionally split into `subdiv` clicks; this single idea
//! covers both polyrhythm (3 vs 4 pulses over the same span) and polymeter
//! (3 vs 4 pulses of one beat each, i.e. different spans).

use crate::ratio::Ratio;

/// Loudness class of a click. The engine maps this to a gain.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum Accent {
    Silent = 0,
    Ghost = 1,
    Normal = 2,
    Strong = 3,
}

impl Accent {
    pub fn gain(self) -> f32 {
        match self {
            Accent::Silent => 0.0,
            Accent::Ghost => 0.4,
            Accent::Normal => 0.7,
            Accent::Strong => 1.0,
        }
    }
}

/// Index into the engine's sound bank.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct SoundId(pub u8);

#[derive(Clone, Debug, PartialEq)]
pub struct Layer {
    pub name: String,
    /// Number of pulses per cycle. Must be >= 1.
    pub pulses: u32,
    /// Length of one cycle in quarter-note beats. Must be > 0.
    pub span: Ratio,
    /// Clicks per pulse (1 = just the pulse). Must be >= 1.
    pub subdiv: u32,
    /// Level of every click of one cycle (`pulses * subdiv` cells, pulse
    /// first then its subdivisions), cycled if shorter. Empty = first click
    /// Strong, other pulses Normal, subdivisions Ghost.
    pub pattern: Vec<Accent>,
    pub sound: SoundId,
    pub sub_sound: SoundId,
    /// Linear gain 0..=1.
    pub gain: f32,
    /// -1 (left) ..= 1 (right).
    pub pan: f32,
    pub muted: bool,
    /// Swing in permille of a pair of subdivisions: where the second click
    /// of each pair sits. 500 = straight, 667 = triplet shuffle, 750 = dotted.
    /// Only acts when `subdiv` is even. Must be 500..=750.
    pub swing: u16,
    /// Humanize: largest displacement of a click from its grid position, in
    /// permille of the distance to its nearest neighbour. Must be 0..=250.
    /// Always relative to the grid, so it can never accumulate.
    pub humanize: u16,
}

pub const SWING_STRAIGHT: u16 = 500;
pub const MAX_SWING: u16 = 750;
pub const MAX_HUMANIZE: u16 = 250;

impl Layer {
    pub fn new(pulses: u32, span: Ratio) -> Layer {
        Layer {
            name: String::new(),
            pulses,
            span,
            subdiv: 1,
            pattern: Vec::new(),
            sound: SoundId(0),
            sub_sound: SoundId(1),
            gain: 1.0,
            pan: 0.0,
            muted: false,
            swing: SWING_STRAIGHT,
            humanize: 0,
        }
    }

    /// Clicks per cycle.
    pub fn clicks_per_cycle(&self) -> u64 {
        self.pulses as u64 * self.subdiv as u64
    }

    /// Level of click `cell` of the cycle (`pulse * subdiv + sub`).
    pub fn level(&self, cell: u64) -> Accent {
        if self.pattern.is_empty() {
            if cell == 0 {
                Accent::Strong
            } else if cell % self.subdiv as u64 == 0 {
                Accent::Normal
            } else {
                Accent::Ghost
            }
        } else {
            self.pattern[(cell % self.pattern.len() as u64) as usize]
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Tempo {
    /// Constant tempo in milli-BPM (120_000 = 120.000 BPM).
    Constant(u32),
    /// Linear-in-BPM ramp across the section, in milli-BPM.
    Ramp { from: u32, to: u32 },
}

#[derive(Clone, Debug, PartialEq)]
pub struct Section {
    pub name: String,
    pub tempo: Tempo,
    /// Length of one repeat in quarter-note beats. Must be > 0.
    pub length: Ratio,
    /// Number of times the section plays. Must be >= 1.
    pub repeats: u32,
    /// Length of one bar in quarter-note beats (used to count bars for the
    /// disappearing click). Must be > 0.
    pub bar: Ratio,
    pub layers: Vec<Layer>,
}

impl Section {
    pub fn new(tempo: Tempo, length: Ratio) -> Section {
        Section { name: String::new(), tempo, length, repeats: 1, bar: length, layers: Vec::new() }
    }
}

/// Disappearing click: `play` bars sound, then `mute` bars stay silent, in a
/// loop. Time keeps running through the silence, so the click comes back
/// exactly on the grid.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Gap {
    pub play: u32,
    pub mute: u32,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Program {
    pub sections: Vec<Section>,
    /// Loop the whole program forever (drift-free: each pass is placed by
    /// exact multiplication, not by chaining).
    pub looping: bool,
    /// Disappearing click, if enabled.
    pub gap: Option<Gap>,
    /// Seed of the humanize displacement: same seed, same feel.
    pub seed: u64,
}

impl Program {
    pub fn new(sections: Vec<Section>, looping: bool) -> Program {
        Program { sections, looping, gap: None, seed: 0 }
    }

    /// A plain metronome: `beats` pulses in one bar at `bpm`, looping.
    pub fn simple(bpm_milli: u32, beats: u32) -> Program {
        let mut s = Section::new(Tempo::Constant(bpm_milli), Ratio::int(beats as u128));
        s.layers.push(Layer::new(beats, Ratio::int(beats as u128)));
        Program::new(vec![s], true)
    }
}

pub const MIN_MILLI_BPM: u32 = 1_000; // 1 BPM
pub const MAX_MILLI_BPM: u32 = 1_000_000; // 1000 BPM
pub const MAX_LAYERS: usize = 16;
pub const MAX_SUBDIV: u32 = 64;
pub const MAX_PULSES: u32 = 1024;
