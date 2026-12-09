//! Real-time event generator.
//!
//! `Sequencer::next_event(limit)` yields click events in non-decreasing sample
//! order. After construction it performs **no heap allocation**: the cursor
//! vector is sized for the largest section up front and only cleared/refilled
//! afterwards. All arithmetic is bounded integer math on `u128`, so a call
//! takes a few microseconds at worst and never blocks.
//!
//! Every event position is computed *from the section origin by closed form*
//! (`origin + n * span/(pulses*subdiv) * samples_per_beat`), never by adding
//! the previous interval, so there is nothing to accumulate and nothing to
//! drift.
//!
//! Absolute stream position of an event is
//! `(program_time + start_plus) - start_minus`. A fresh sequencer has
//! `start_minus == 0`. After a live edit (`retarget`) `start_minus` is the
//! program time already elapsed under the *new* timeline, which makes the
//! current beat land exactly on "now" while keeping every layer's phase.

use std::sync::Arc;

use crate::model::*;
use crate::ratio::Ratio;
use crate::timeline::{Kind, Timeline, ramp_seconds};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Event {
    /// Absolute stream position in samples.
    pub sample: u64,
    pub section: u16,
    pub layer: u16,
    /// Pulse index within the cycle.
    pub pulse: u32,
    /// 0 for the pulse itself, 1.. for subdivision clicks.
    pub sub: u32,
    /// Which pass of the program (for looping programs).
    pub pass: u64,
    pub repeat: u32,
    pub accent: Accent,
    pub sound: SoundId,
    /// `accent.gain() * layer.gain`.
    pub gain: f32,
    pub pan: f32,
    pub muted: bool,
    /// Bars elapsed since the program started (counting every pass).
    pub bar: u64,
    /// Inside the silent part of the disappearing click: not to be sounded.
    pub silent: bool,
}

/// Where in the program a given instant falls.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Position {
    pub pass: u64,
    pub section: usize,
    pub repeat: u32,
    /// Quarter-note beats since the start of that repeat.
    pub beat: Ratio,
}

#[derive(Clone, Copy, Debug)]
struct Cursor {
    n: u64,
    next: u64,
    done: bool,
}

enum Slot {
    At(u64),
    Done,
    Overflow,
}

const BEAT_RESOLUTION: u128 = 1 << 20;

pub struct Sequencer {
    tl: Arc<Timeline>,
    start_plus: u64,
    start_minus: Ratio,
    pass: u64,
    sec: usize,
    rep: u32,
    rep_origin: Ratio,
    /// Absolute sample of the current repeat origin (0 if it lies before the
    /// stream started).
    origin_sample: u64,
    /// First click index to emit per layer in the very first repeat after a
    /// resume; zero otherwise. Consumed by `init_repeat`.
    first_beat: Ratio,
    cursors: Vec<Cursor>,
    finished: bool,
}

impl Sequencer {
    pub fn new(tl: Arc<Timeline>, start: u64) -> Sequencer {
        let cap = tl.max_layers;
        let mut s = Sequencer {
            tl,
            start_plus: start,
            start_minus: Ratio::ZERO,
            pass: 0,
            sec: 0,
            rep: 0,
            rep_origin: Ratio::ZERO,
            origin_sample: start,
            first_beat: Ratio::ZERO,
            cursors: Vec::with_capacity(cap),
            finished: false,
        };
        s.init_repeat();
        s
    }

    /// Rewind to the start of the program with beat 0 at `start`. Does not
    /// allocate, so it is safe to call on the audio thread.
    pub fn restart_at(&mut self, start: u64) {
        self.start_plus = start;
        self.start_minus = Ratio::ZERO;
        self.pass = 0;
        self.sec = 0;
        self.rep = 0;
        self.first_beat = Ratio::ZERO;
        self.finished = false;
        self.init_repeat();
    }

    pub fn timeline(&self) -> &Arc<Timeline> {
        &self.tl
    }

    pub fn is_finished(&self) -> bool {
        self.finished
    }

    pub fn current_origin(&self) -> u64 {
        self.origin_sample
    }

    pub fn current_section(&self) -> usize {
        self.sec
    }

    /// Program-time origin of a repeat, in samples (before start offsets).
    fn repeat_origin(&self, pass: u64, sec: usize, rep: u32) -> Option<Ratio> {
        let t = &self.tl.sections[sec];
        let p = self.tl.total.checked_mul_int(pass as u128)?;
        let r = t.len.checked_mul_int(rep as u128)?;
        p.checked_add(t.offset)?.checked_add(r)
    }

    /// `x + start_plus - start_minus`, clamped at zero.
    fn to_stream(&self, x: Ratio) -> Option<Ratio> {
        let up = x.checked_add(Ratio::int(self.start_plus as u128))?;
        Some(up.checked_sub(self.start_minus).unwrap_or(Ratio::ZERO))
    }

    fn init_repeat(&mut self) {
        let Some(origin) = self.repeat_origin(self.pass, self.sec, self.rep) else {
            self.finished = true;
            return;
        };
        let abs = self
            .to_stream(origin)
            .and_then(|r| r.round())
            .and_then(|v| u64::try_from(v).ok());
        let Some(abs) = abs else {
            self.finished = true;
            return;
        };
        self.rep_origin = origin;
        self.origin_sample = abs;
        let first = core::mem::replace(&mut self.first_beat, Ratio::ZERO);
        self.cursors.clear();
        let nlayers = self.tl.program.sections[self.sec].layers.len();
        for li in 0..nlayers {
            let layer = &self.tl.program.sections[self.sec].layers[li];
            let per = layer.clicks_per_cycle() as u128;
            // Smallest n with n*span/per >= first  ->  ceil(first*per/span).
            let n0 = match first
                .checked_mul_int(per)
                .and_then(|x| x.checked_div(layer.span))
                .map(|x| x.floor() + (x.den() > 1) as u128)
                .and_then(|x| u64::try_from(x).ok())
            {
                Some(n) => n,
                None => {
                    self.finished = true;
                    return;
                }
            };
            // With swing a delayed click may still lie ahead of `first`.
            let n0 = if n0 > 0 && layer.swing != SWING_STRAIGHT {
                match Self::grid_beat(layer, n0 - 1) {
                    Some(b) if b >= first => n0 - 1,
                    _ => n0,
                }
            } else {
                n0
            };
            let c = match self.slot(li, n0) {
                Slot::At(s) => Cursor { n: n0, next: s, done: false },
                Slot::Done => Cursor { n: n0, next: 0, done: true },
                Slot::Overflow => {
                    self.finished = true;
                    return;
                }
            };
            self.cursors.push(c);
        }
    }

    /// Grid position of click `n` of `layer`, in click units (1 = one
    /// straight subdivision), as a fraction over 1000. Swing delays the
    /// second click of every pair of subdivisions.
    fn unit_pos(layer: &Layer, n: u64) -> u128 {
        let sub = n % layer.subdiv as u64;
        if layer.subdiv % 2 == 0 && sub % 2 == 1 {
            (n as u128 - 1) * 1000 + 2 * layer.swing as u128
        } else {
            n as u128 * 1000
        }
    }

    /// Beat (from the repeat origin) of click `n` on the grid, swing included.
    fn grid_beat(layer: &Layer, n: u64) -> Option<Ratio> {
        let per_cycle = layer.clicks_per_cycle() as u128;
        Ratio::new(Self::unit_pos(layer, n).checked_mul(layer.span.num())?, per_cycle.checked_mul(layer.span.den())?.checked_mul(1000)?)
    }

    /// Humanize displacement of click `n`: a signed fraction (over 2^16) of
    /// the distance to its nearest neighbour. Deterministic in the seed and
    /// the click's place in the program, so nothing is stored or accumulated.
    fn human_q(&self, li: usize, layer: &Layer, n: u64) -> i64 {
        // The first click of a repeat stays on the grid: it anchors the bar.
        if layer.humanize == 0 || n == 0 {
            return 0;
        }
        let mut x = self.tl.program.seed
            ^ (li as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15)
            ^ self.pass.wrapping_mul(0xC2B2_AE3D_27D4_EB4F)
            ^ ((self.sec as u64) << 48)
            ^ ((self.rep as u64) << 24).wrapping_mul(0x1656_67B1_9E37_79F9)
            ^ n.wrapping_mul(0xD6E8_FEB8_6659_FD93);
        // splitmix64
        x = x.wrapping_add(0x9E37_79B9_7F4A_7C15);
        x = (x ^ (x >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        x = (x ^ (x >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        x ^= x >> 31;
        // Two uniforms summed: triangular in -1..1 (small moves are likelier).
        let u1 = (x >> 40) as f64 / (1u64 << 24) as f64;
        let u2 = ((x >> 16) & 0xFF_FFFF) as f64 / (1u64 << 24) as f64;
        let r = u1 + u2 - 1.0;
        (r * layer.humanize as f64 / 1000.0 * 65536.0).round() as i64
    }

    /// Beat at which click `n` actually sounds (grid + humanize), or `None`
    /// once the grid position is past the end of the repeat.
    fn click_beat(&self, li: usize, n: u64) -> Result<Option<Ratio>, ()> {
        let sec = &self.tl.program.sections[self.sec];
        let layer = &sec.layers[li];
        let beat = Self::grid_beat(layer, n).ok_or(())?;
        if beat >= sec.length {
            return Ok(None);
        }
        let q = self.human_q(li, layer, n);
        if q == 0 {
            return Ok(Some(beat));
        }
        // Distance to the nearest neighbour, in thousandths of a click unit.
        let here = Self::unit_pos(layer, n);
        let before = here - Self::unit_pos(layer, n - 1);
        let after = Self::unit_pos(layer, n + 1) - here;
        let gap = before.min(after);
        let per_cycle = layer.clicks_per_cycle() as u128;
        let moved = (|| {
            let d = Ratio::new(
                gap.checked_mul(q.unsigned_abs() as u128)?.checked_mul(layer.span.num())?,
                per_cycle.checked_mul(layer.span.den())?.checked_mul(1000 * 65536)?,
            )?;
            if q > 0 { beat.checked_add(d) } else { beat.checked_sub(d) }
        })();
        Ok(Some(match moved {
            Some(b) if b < sec.length => b,
            _ => beat,
        }))
    }

    /// Absolute sample of click `n` of layer `li` in the current repeat.
    fn slot(&self, li: usize, n: u64) -> Slot {
        let beat = match self.click_beat(li, n) {
            Ok(Some(b)) => b,
            Ok(None) => return Slot::Done,
            Err(()) => return Slot::Overflow,
        };
        let t = &self.tl.sections[self.sec];
        let pos = match t.kind {
            Kind::Const { samples_per_beat } => (|| {
                let off = beat.checked_mul(samples_per_beat)?;
                self.to_stream(self.rep_origin.checked_add(off)?)?.round()
            })(),
            Kind::Ramp { from, to, length_beats, sample_rate } => (|| {
                let secs = ramp_seconds(from, to, length_beats, beat.to_f64());
                let off = ((secs * sample_rate).round().max(0.0) as u128).min(t.len.floor());
                let o = self.rep_origin.round()?.checked_add(off)?;
                self.to_stream(Ratio::int(o))?.round()
            })(),
        };
        match pos.and_then(|v| u64::try_from(v).ok()) {
            Some(v) => Slot::At(v),
            None => Slot::Overflow,
        }
    }

    /// Bars elapsed since the program started at grid click `n` of `li`.
    fn bar_of(&self, li: usize, n: u64) -> u64 {
        let sec = &self.tl.program.sections[self.sec];
        let t = &self.tl.sections[self.sec];
        (|| {
            let within = Self::grid_beat(&sec.layers[li], n)?.checked_div(sec.bar)?;
            let bars = self
                .tl
                .total_bars
                .checked_mul_int(self.pass as u128)?
                .checked_add(t.bars_before)?
                .checked_add(t.bars.checked_mul_int(self.rep as u128)?)?
                .checked_add(within)?;
            u64::try_from(bars.floor()).ok()
        })()
        .unwrap_or(0)
    }

    fn advance_repeat(&mut self) {
        let sections = &self.tl.program.sections;
        self.rep += 1;
        if self.rep >= sections[self.sec].repeats {
            self.rep = 0;
            self.sec += 1;
            if self.sec >= sections.len() {
                if self.tl.program.looping {
                    self.sec = 0;
                    match self.pass.checked_add(1) {
                        Some(p) => self.pass = p,
                        None => {
                            self.finished = true;
                            return;
                        }
                    }
                } else {
                    // Keep `sec` a valid index: `pending` and friends are
                    // still called every audio block after the end.
                    self.sec = sections.len() - 1;
                    self.finished = true;
                    return;
                }
            }
        }
        self.init_repeat();
    }

    /// Next event strictly before `limit` (absolute samples), or `None` if
    /// the next event is at or after `limit` (or the program has ended).
    /// Call repeatedly with the end of the current audio block as `limit`.
    pub fn next_event(&mut self, limit: u64) -> Option<Event> {
        loop {
            if self.finished {
                return None;
            }
            let mut best: Option<usize> = None;
            for (i, c) in self.cursors.iter().enumerate() {
                if c.done {
                    continue;
                }
                match best {
                    Some(b) if self.cursors[b].next <= c.next => {}
                    _ => best = Some(i),
                }
            }
            match best {
                Some(i) => {
                    if self.cursors[i].next >= limit {
                        return None;
                    }
                    return Some(self.take(i));
                }
                None => {
                    if self.origin_sample >= limit {
                        return None;
                    }
                    self.advance_repeat();
                }
            }
        }
    }

    fn take(&mut self, li: usize) -> Event {
        let c = self.cursors[li];
        let layer = &self.tl.program.sections[self.sec].layers[li];
        let subdiv = layer.subdiv as u64;
        let within = c.n % layer.clicks_per_cycle();
        let pulse = (within / subdiv) as u32;
        let sub = (within % subdiv) as u32;
        let accent = layer.level(within);
        let sound = if sub == 0 { layer.sound } else { layer.sub_sound };
        let bar = self.bar_of(li, c.n);
        let silent = self
            .tl
            .program
            .gap
            .is_some_and(|g| bar % (g.play as u64 + g.mute as u64) >= g.play as u64);
        let ev = Event {
            sample: c.next,
            section: self.sec as u16,
            layer: li as u16,
            pulse,
            sub,
            pass: self.pass,
            repeat: self.rep,
            accent,
            sound,
            gain: accent.gain() * layer.gain,
            pan: layer.pan,
            muted: layer.muted,
            bar,
            silent,
        };
        let n = c.n + 1;
        self.cursors[li] = match self.slot(li, n) {
            Slot::At(s) => Cursor { n, next: s.max(c.next), done: false },
            Slot::Done => Cursor { n, next: 0, done: true },
            Slot::Overflow => {
                self.finished = true;
                Cursor { n, next: 0, done: true }
            }
        };
        ev
    }

    /// Absolute sample at which the current repeat ends (= start of the next).
    pub fn repeat_end_sample(&self) -> Option<u64> {
        if self.finished {
            return None;
        }
        let len = self.tl.sections.get(self.sec)?.len;
        let end = self.rep_origin.checked_add(len)?;
        u64::try_from(self.to_stream(end)?.round()?).ok()
    }

    /// Fill `out[layer]` with the sample of each layer's next pending click.
    /// A layer with no more clicks in this repeat reports the repeat end.
    /// Layers beyond the current section's count get `u64::MAX`.
    /// Allocation-free; meant for publishing UI phase information.
    pub fn pending(&self, out: &mut [u64]) {
        if self.finished {
            out.fill(u64::MAX);
            return;
        }
        let end = self.repeat_end_sample().unwrap_or(u64::MAX);
        for (i, o) in out.iter_mut().enumerate() {
            *o = match self.cursors.get(i) {
                Some(c) if !c.done => c.next,
                Some(_) => end,
                None => u64::MAX,
            };
        }
    }

    // ---- live position / retargeting ---------------------------------

    fn step_back(&self, pass: u64, sec: usize, rep: u32) -> Option<(u64, usize, u32)> {
        if rep > 0 {
            return Some((pass, sec, rep - 1));
        }
        if sec > 0 {
            let s = sec - 1;
            return Some((pass, s, self.tl.program.sections[s].repeats - 1));
        }
        if pass > 0 {
            let s = self.tl.program.sections.len() - 1;
            return Some((pass - 1, s, self.tl.program.sections[s].repeats - 1));
        }
        None
    }

    /// Which program position is playing at absolute sample `now`?
    /// Because the sequencer looks ahead, its state can be several repeats
    /// past `now`; this steps back until the repeat contains it.
    pub fn position_at(&self, now: u64) -> Option<Position> {
        if self.finished {
            return None;
        }
        // Program time corresponding to `now`.
        let t_prog = Ratio::int(now as u128)
            .checked_add(self.start_minus)?
            .checked_sub(Ratio::int(self.start_plus as u128))?;
        let (mut pass, mut sec, mut rep) = (self.pass, self.sec, self.rep);
        let mut origin = self.repeat_origin(pass, sec, rep)?;
        while origin > t_prog {
            let (p, s, r) = self.step_back(pass, sec, rep)?;
            (pass, sec, rep) = (p, s, r);
            origin = self.repeat_origin(pass, sec, rep)?;
        }
        let elapsed = t_prog.checked_sub(origin)?;
        let t = &self.tl.sections[sec];
        let beat = match t.kind {
            Kind::Const { samples_per_beat } => elapsed.checked_div(samples_per_beat)?,
            Kind::Ramp { from, to, length_beats, sample_rate } => {
                // Invert t = 60L/d * ln(1 + d b / (L f)).
                let secs = elapsed.to_f64() / sample_rate;
                let d = to - from;
                let b = if d.abs() < 1e-9 * from {
                    secs * from / 60.0
                } else {
                    (secs * d / (60.0 * length_beats)).exp_m1() * length_beats * from / d
                };
                let q = (b.max(0.0) * BEAT_RESOLUTION as f64).round() as u128;
                Ratio::new(q, BEAT_RESOLUTION)?
            }
        };
        Some(Position { pass, section: sec, repeat: rep, beat })
    }

    /// Make `self` (a freshly built sequencer for an edited program) continue
    /// from `old`'s musical position at sample `now`: same section, repeat
    /// and beat, so layers keep their phase while tempo/structure change.
    /// Allocation-free. Falls back to a restart at `now` if the position
    /// cannot be mapped.
    pub fn retarget_from(&mut self, old: &Sequencer, now: u64) {
        let Some(p) = old.position_at(now) else {
            self.restart_at(now);
            return;
        };
        if self.map_position(p, now).is_none() {
            self.restart_at(now);
        }
    }

    fn map_position(&mut self, p: Position, now: u64) -> Option<()> {
        let secs = &self.tl.program.sections;
        let (mut sec, mut rep, mut pass, mut beat) = (p.section, p.repeat, p.pass, p.beat);
        if sec >= secs.len() {
            sec = secs.len() - 1;
            rep = secs[sec].repeats - 1;
            beat = secs[sec].length;
        }
        if rep >= secs[sec].repeats {
            rep = secs[sec].repeats - 1;
            beat = secs[sec].length;
        }
        if beat >= secs[sec].length {
            // Edited section got shorter than the position: start of the next.
            beat = Ratio::ZERO;
            rep += 1;
            if rep >= secs[sec].repeats {
                rep = 0;
                sec += 1;
                if sec >= secs.len() {
                    if !self.tl.program.looping {
                        return None;
                    }
                    sec = 0;
                    pass = pass.checked_add(1)?;
                }
            }
        }
        let origin = self.repeat_origin(pass, sec, rep)?;
        let t = &self.tl.sections[sec];
        let into = match t.kind {
            Kind::Const { samples_per_beat } => beat.checked_mul(samples_per_beat)?,
            Kind::Ramp { from, to, length_beats, sample_rate } => {
                let secs = ramp_seconds(from, to, length_beats, beat.to_f64());
                Ratio::int(((secs * sample_rate).round().max(0.0) as u128).min(t.len.floor()))
            }
        };
        self.start_plus = now;
        self.start_minus = origin.checked_add(into)?;
        self.pass = pass;
        self.sec = sec;
        self.rep = rep;
        self.first_beat = beat;
        self.finished = false;
        self.init_repeat();
        (!self.finished).then_some(())
    }
}

/// Collect every event strictly before `limit`. Allocates; for tests,
/// offline rendering and UI previews only.
pub fn events_until(tl: &Arc<Timeline>, start: u64, limit: u64) -> Vec<Event> {
    let mut seq = Sequencer::new(tl.clone(), start);
    let mut out = Vec::new();
    while let Some(e) = seq.next_event(limit) {
        out.push(e);
    }
    out
}
