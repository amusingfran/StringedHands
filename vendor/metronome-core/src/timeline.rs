//! Compile a `Program` + sample rate into exact sample-domain timing.
//!
//! This runs off the audio thread (it allocates). It validates the program and
//! precomputes, for every section, its offset and per-repeat length in samples
//! as exact rationals. The real-time `Sequencer` then only does bounded integer
//! arithmetic.
//!
//! Drift-freedom: constant-tempo sections are placed with exact rational
//! arithmetic and rounded *once per event*, so the error of any event is at
//! most half a sample regardless of how long the program has been running.
//! Tempo ramps are the one place a transcendental function appears (the time
//! to traverse a linear BPM ramp is logarithmic); a ramp's total length is
//! rounded to a whole number of samples once per section, so the error is
//! bounded per ramp and never grows with repetition or looping.

use std::fmt;

use crate::model::*;
use crate::ratio::Ratio;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ProgramError {
    NoSections,
    NoLayers,
    SampleRate,
    Tempo { section: usize },
    Length { section: usize },
    Repeats { section: usize },
    TooManyLayers { section: usize },
    Layer { section: usize, layer: usize, reason: &'static str },
    TooDense { section: usize, layer: usize },
    Gap,
    Overflow,
}

impl fmt::Display for ProgramError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{self:?}")
    }
}

impl std::error::Error for ProgramError {}

#[derive(Clone, Copy, Debug)]
pub(crate) enum Kind {
    Const { samples_per_beat: Ratio },
    Ramp { from: f64, to: f64, length_beats: f64, sample_rate: f64 },
}

#[derive(Clone, Debug)]
pub(crate) struct SectionTiming {
    /// Samples from the start of a program pass to the start of this section.
    pub offset: Ratio,
    /// Samples in one repeat.
    pub len: Ratio,
    pub kind: Kind,
    /// Bars from the start of a program pass to the start of this section.
    pub bars_before: Ratio,
    /// Bars in one repeat.
    pub bars: Ratio,
}

/// Seconds to traverse `b` beats of a linear BPM ramp `from..to` over
/// `length` beats. Closed form of ∫ 60/bpm(x) dx.
pub(crate) fn ramp_seconds(from: f64, to: f64, length: f64, b: f64) -> f64 {
    let d = to - from;
    if d.abs() < 1e-9 * from {
        60.0 * b / from
    } else {
        60.0 * length / d * (d * b / (length * from)).ln_1p()
    }
}

#[derive(Clone, Debug)]
pub struct Timeline {
    pub(crate) program: Program,
    pub(crate) sample_rate: u32,
    pub(crate) sections: Vec<SectionTiming>,
    /// Samples in one full pass of the program.
    pub(crate) total: Ratio,
    /// Bars in one full pass.
    pub(crate) total_bars: Ratio,
    pub(crate) max_layers: usize,
}

impl Timeline {
    pub fn new(program: Program, sample_rate: u32) -> Result<Timeline, ProgramError> {
        if !(8_000..=384_000).contains(&sample_rate) {
            return Err(ProgramError::SampleRate);
        }
        if program.sections.is_empty() {
            return Err(ProgramError::NoSections);
        }
        let mut sections = Vec::with_capacity(program.sections.len());
        let mut offset = Ratio::ZERO;
        let mut bars_before = Ratio::ZERO;
        if let Some(g) = program.gap {
            if g.play == 0 || g.mute == 0 {
                return Err(ProgramError::Gap);
            }
        }
        let mut any_layer = false;
        let mut max_layers = 0;
        let sr = sample_rate as u128;

        for (si, s) in program.sections.iter().enumerate() {
            if s.repeats == 0 {
                return Err(ProgramError::Repeats { section: si });
            }
            if s.length.is_zero() || s.bar.is_zero() {
                return Err(ProgramError::Length { section: si });
            }
            if s.layers.len() > MAX_LAYERS {
                return Err(ProgramError::TooManyLayers { section: si });
            }
            any_layer |= !s.layers.is_empty();
            max_layers = max_layers.max(s.layers.len());

            let (kind, len, fastest_spb) = match s.tempo {
                Tempo::Constant(m) => {
                    check_bpm(m, si)?;
                    let spb = Ratio::new(60_000 * sr, m as u128).ok_or(ProgramError::Overflow)?;
                    let len = s.length.checked_mul(spb).ok_or(ProgramError::Overflow)?;
                    (Kind::Const { samples_per_beat: spb }, len, spb.to_f64())
                }
                Tempo::Ramp { from, to } => {
                    check_bpm(from, si)?;
                    check_bpm(to, si)?;
                    let (f, t) = (from as f64 / 1000.0, to as f64 / 1000.0);
                    let l = s.length.to_f64();
                    let secs = ramp_seconds(f, t, l, l);
                    let samples = (secs * sample_rate as f64).round();
                    if !samples.is_finite() || samples < 1.0 || samples > 1e18 {
                        return Err(ProgramError::Length { section: si });
                    }
                    let fastest = 60_000.0 * sample_rate as f64 / from.max(to) as f64;
                    (
                        Kind::Ramp { from: f, to: t, length_beats: l, sample_rate: sample_rate as f64 },
                        Ratio::int(samples as u128),
                        fastest,
                    )
                }
            };

            for (li, l) in s.layers.iter().enumerate() {
                let bad = |reason| ProgramError::Layer { section: si, layer: li, reason };
                if l.pulses == 0 || l.pulses > MAX_PULSES {
                    return Err(bad("pulses out of range"));
                }
                if l.subdiv == 0 || l.subdiv > MAX_SUBDIV {
                    return Err(bad("subdiv out of range"));
                }
                if l.span.is_zero() {
                    return Err(bad("span is zero"));
                }
                if !(SWING_STRAIGHT..=MAX_SWING).contains(&l.swing) {
                    return Err(bad("swing out of range"));
                }
                if l.humanize > MAX_HUMANIZE {
                    return Err(bad("humanize out of range"));
                }
                if !l.gain.is_finite() || !(0.0..=1.0).contains(&l.gain) {
                    return Err(bad("gain out of range"));
                }
                if !l.pan.is_finite() || !(-1.0..=1.0).contains(&l.pan) {
                    return Err(bad("pan out of range"));
                }
                // Reject click densities the voice engine could never honour.
                // Swing and humanize can bring two clicks closer together.
                let squeeze = 2.0 * (1.0 - l.swing as f64 / 1000.0) * (1.0 - 2.0 * l.humanize as f64 / 1000.0);
                let interval = l.span.to_f64() / l.clicks_per_cycle() as f64 * fastest_spb * squeeze;
                if interval < MIN_CLICK_INTERVAL_SAMPLES {
                    return Err(ProgramError::TooDense { section: si, layer: li });
                }
            }

            let section_total = len
                .checked_mul_int(s.repeats as u128)
                .ok_or(ProgramError::Overflow)?;
            let bars = s.length.checked_div(s.bar).ok_or(ProgramError::Overflow)?;
            sections.push(SectionTiming { offset, len, kind, bars_before, bars });
            offset = offset.checked_add(section_total).ok_or(ProgramError::Overflow)?;
            bars_before = bars
                .checked_mul_int(s.repeats as u128)
                .and_then(|b| bars_before.checked_add(b))
                .ok_or(ProgramError::Overflow)?;
        }
        if !any_layer {
            return Err(ProgramError::NoLayers);
        }
        Ok(Timeline { program, sample_rate, sections, total: offset, total_bars: bars_before, max_layers })
    }

    pub fn program(&self) -> &Program {
        &self.program
    }

    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }

    /// Exact samples in one pass of the program.
    pub fn pass_length(&self) -> Ratio {
        self.total
    }
}

fn check_bpm(m: u32, section: usize) -> Result<(), ProgramError> {
    if (MIN_MILLI_BPM..=MAX_MILLI_BPM).contains(&m) {
        Ok(())
    } else {
        Err(ProgramError::Tempo { section })
    }
}

/// Closest two clicks of one layer may be, in samples (~0.7 ms @ 48 kHz).
pub const MIN_CLICK_INTERVAL_SAMPLES: f64 = 32.0;
