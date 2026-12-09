//! Polymeter's metronome inside the Hub (decision 17): a module of its own, always available and
//! independent of the song's click. The records, conversions and `snapshot` are Polymeter's
//! `metronome-ffi` (copied 2026-12-07, see `vendor/ORIGIN.md`); the engine object no longer opens a
//! stream of its own but runs on the Hub's shared output, so `MetronomeKit` works unchanged.

use std::sync::atomic::Ordering;
use std::sync::Arc;

use metronome_core as core;
use metronome_engine::mixer::MAX_LAYERS;

use crate::host::{host, Msg};

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum MetronomeError {
    #[error("invalid program: {message}")]
    InvalidProgram { message: String },
    #[error("audio error: {message}")]
    Audio { message: String },
}

#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct RatioSpec {
    pub num: u64,
    pub den: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, uniffi::Enum)]
pub enum AccentSpec {
    Silent,
    Ghost,
    Normal,
    Strong,
}

#[derive(Clone, Copy, Debug, PartialEq, uniffi::Enum)]
pub enum TempoSpec {
    Constant { milli_bpm: u32 },
    Ramp { from_milli_bpm: u32, to_milli_bpm: u32 },
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct LayerSpec {
    pub name: String,
    pub pulses: u32,
    pub span: RatioSpec,
    pub subdiv: u32,
    /// Level of each click of one cycle (pulses × subdiv cells); empty = default.
    pub pattern: Vec<AccentSpec>,
    pub sound: u8,
    pub sub_sound: u8,
    pub gain: f32,
    pub pan: f32,
    pub muted: bool,
    /// 500 (straight) ..= 750: where the second click of each pair sits.
    pub swing_permille: u16,
    /// 0 ..= 250: largest displacement, in permille of the click spacing.
    pub humanize_permille: u16,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct SectionSpec {
    pub name: String,
    pub tempo: TempoSpec,
    pub length: RatioSpec,
    pub repeats: u32,
    /// Beats in one bar (for counting bars).
    pub bar: RatioSpec,
    pub layers: Vec<LayerSpec>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ProgramSpec {
    pub sections: Vec<SectionSpec>,
    pub looping: bool,
    /// Disappearing click: bars that sound and bars that stay silent
    /// (either one 0 = off).
    pub gap_play: u32,
    pub gap_mute: u32,
    /// Seed of the humanize displacement.
    pub seed: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct LayerPhase {
    /// False if the layer has no click information (not playing / unused).
    pub active: bool,
    /// 0..1 progress from the click being heard to the next one.
    pub phase: f32,
    /// 0..1 position within the layer's full cycle (for ring/clock drawing).
    pub cycle_phase: f32,
    /// Seconds since the current click was heard.
    pub since_click: f32,
    /// Seconds until the next click is heard.
    pub until_next: f32,
    /// Pulse and subdivision index of the click currently heard.
    pub pulse: u32,
    pub sub: u32,
    pub accent: AccentSpec,
    pub muted: bool,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct TransportSnapshot {
    pub playing: bool,
    pub sample_rate: u32,
    /// Estimated audio-clock position of what is audible right now, in samples.
    pub heard_sample: u64,
    pub output_latency_ms: f32,
    /// Where the most recently heard click sits in the program.
    pub section: u32,
    pub repeat: u32,
    pub pass: u64,
    /// Bars elapsed since the program started.
    pub bar: u64,
    /// The bar being heard is a silent one (disappearing click).
    pub silent: bool,
    pub layers: Vec<LayerPhase>,
}

fn ratio_to_core(r: RatioSpec) -> Result<core::Ratio, MetronomeError> {
    core::Ratio::new(r.num as u128, r.den as u128).ok_or(MetronomeError::InvalidProgram {
        message: "ratio with zero denominator".into(),
    })
}

fn accent_to_core(a: AccentSpec) -> core::Accent {
    match a {
        AccentSpec::Silent => core::Accent::Silent,
        AccentSpec::Ghost => core::Accent::Ghost,
        AccentSpec::Normal => core::Accent::Normal,
        AccentSpec::Strong => core::Accent::Strong,
    }
}

fn accent_from_core(a: core::Accent) -> AccentSpec {
    match a {
        core::Accent::Silent => AccentSpec::Silent,
        core::Accent::Ghost => AccentSpec::Ghost,
        core::Accent::Normal => AccentSpec::Normal,
        core::Accent::Strong => AccentSpec::Strong,
    }
}

fn program_to_core(p: &ProgramSpec) -> Result<core::Program, MetronomeError> {
    let mut sections = Vec::with_capacity(p.sections.len());
    for s in &p.sections {
        let mut layers = Vec::with_capacity(s.layers.len());
        for l in &s.layers {
            layers.push(core::Layer {
                name: l.name.clone(),
                pulses: l.pulses,
                span: ratio_to_core(l.span)?,
                subdiv: l.subdiv,
                pattern: l.pattern.iter().copied().map(accent_to_core).collect(),
                sound: core::SoundId(l.sound),
                sub_sound: core::SoundId(l.sub_sound),
                gain: l.gain,
                pan: l.pan,
                muted: l.muted,
                swing: l.swing_permille,
                humanize: l.humanize_permille,
            });
        }
        sections.push(core::Section {
            name: s.name.clone(),
            tempo: match s.tempo {
                TempoSpec::Constant { milli_bpm } => core::Tempo::Constant(milli_bpm),
                TempoSpec::Ramp { from_milli_bpm, to_milli_bpm } => {
                    core::Tempo::Ramp { from: from_milli_bpm, to: to_milli_bpm }
                }
            },
            length: ratio_to_core(s.length)?,
            repeats: s.repeats,
            bar: ratio_to_core(s.bar)?,
            layers,
        });
    }
    let gap = (p.gap_play > 0 && p.gap_mute > 0).then_some(core::Gap { play: p.gap_play, mute: p.gap_mute });
    Ok(core::Program { sections, looping: p.looping, gap, seed: p.seed })
}

pub(crate) fn compile(p: &ProgramSpec, sample_rate: u32) -> Result<Arc<core::Timeline>, MetronomeError> {
    let prog = program_to_core(p)?;
    core::Timeline::new(prog, sample_rate)
        .map(Arc::new)
        .map_err(|e| MetronomeError::InvalidProgram { message: format!("{e}") })
}

/// Check a program without playing it.
#[uniffi::export]
pub fn validate_program(program: ProgramSpec, sample_rate: u32) -> Result<(), MetronomeError> {
    compile(&program, sample_rate).map(|_| ())
}

/// A plain 4/4 click at the given tempo.
#[uniffi::export]
pub fn simple_program(milli_bpm: u32, beats: u32) -> ProgramSpec {
    let span = RatioSpec { num: beats as u64, den: 1 };
    ProgramSpec {
        sections: vec![SectionSpec {
            name: "Main".into(),
            tempo: TempoSpec::Constant { milli_bpm },
            length: span,
            repeats: 1,
            bar: span,
            layers: vec![LayerSpec {
                name: "Beat".into(),
                pulses: beats,
                span,
                subdiv: 1,
                pattern: vec![],
                sound: 0,
                sub_sound: 1,
                gain: 1.0,
                pan: 0.0,
                muted: false,
                swing_permille: 500,
                humanize_permille: 0,
            }],
        }],
        looping: true,
        gap_play: 0,
        gap_mute: 0,
        seed: 0,
    }
}

/// Health of the audio clock and device, for the in-app timing self-check.
#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct Diagnostics {
    pub device_name: String,
    /// Rate the stream (and every compiled timeline) runs at.
    pub sample_rate: u32,
    /// Rate the device reports right now.
    pub device_rate: f64,
    /// Frames per second the device really delivers, measured against the
    /// computer's clock (0 until there is enough history).
    pub measured_rate: f64,
    /// Error of the device's clock in parts per million (+ = fast).
    pub drift_ppm: f64,
    /// Seconds of history behind the measurement.
    pub measured_over_s: f64,
    /// The metronome is being held on the computer's clock.
    pub clock_locked: bool,
    /// Metronome time minus real time, in milliseconds, while locked.
    pub phase_ms: f64,
    pub buffer_frames: u32,
    pub output_latency_ms: f32,
    pub bluetooth: bool,
    pub late_callbacks: u64,
    pub max_gap_ms: f32,
    /// Times the audio stream was reopened (device or rate change, error).
    pub reopens: u32,
    pub last_event: String,
    pub running: bool,
}


pub(crate) fn shape_of(t: &core::Timeline) -> Vec<Vec<(u32, u32)>> {
    t.program()
        .sections
        .iter()
        .map(|s| s.layers.iter().map(|l| (l.pulses, l.subdiv)).collect())
        .collect()
}

#[derive(uniffi::Object)]
pub struct MetronomeEngine {}

#[uniffi::export]
impl MetronomeEngine {
    /// Attach to the Hub's output. Never fails here: the stream opens when something plays.
    #[uniffi::constructor]
    pub fn new() -> Result<Arc<MetronomeEngine>, MetronomeError> {
        host();
        Ok(Arc::new(MetronomeEngine {}))
    }

    /// Rate of the stream right now (it can change if the device changes).
    pub fn sample_rate(&self) -> u32 { host().metro_rate.load(Ordering::Relaxed) }

    /// Start (or restart) the program from its beginning.
    pub fn play(&self, program: ProgramSpec) -> Result<(), MetronomeError> {
        compile(&program, self.sample_rate())?;
        host().post(Msg::MPlay(program));
        Ok(())
    }

    /// Swap in an edited program while playing, keeping the beat phase.
    pub fn update(&self, program: ProgramSpec) -> Result<(), MetronomeError> {
        compile(&program, self.sample_rate())?;
        host().post(Msg::MUpdate(program));
        Ok(())
    }

    /// Audio clock and device health (updated twice a second while sounding).
    pub fn diagnostics(&self) -> Diagnostics { host().diag.lock().unwrap().clone() }

    pub fn stop(&self) -> Result<(), MetronomeError> {
        host().post(Msg::MStop);
        Ok(())
    }

    pub fn set_master_gain(&self, gain: f32) -> Result<(), MetronomeError> {
        host().post(Msg::MMaster(gain));
        Ok(())
    }

    pub fn set_layer_muted(&self, layer: u8, muted: bool) -> Result<(), MetronomeError> {
        host().post(Msg::MMute(layer, muted));
        Ok(())
    }

    pub fn set_layer_gain(&self, layer: u8, gain: f32) -> Result<(), MetronomeError> {
        host().post(Msg::MGain(layer, gain));
        Ok(())
    }

    /// Hold the metronome on the computer's clock (true, the default) or follow the device clock.
    pub fn set_clock_discipline(&self, on: bool) -> Result<(), MetronomeError> {
        host().post(Msg::MDiscipline(on));
        Ok(())
    }

    /// Per-frame transport state for animation. Cheap; never touches the
    /// audio thread (only atomics and a short, uncontended mutex).
    pub fn snapshot(&self) -> TransportSnapshot {
        let h0 = host();
        let s = h0.metro.lock().unwrap().clone();
        let sr = self.sample_rate() as f64;
        let playing = s.playing.load(Ordering::Relaxed);
        let pos = s.position.load(Ordering::Relaxed) as f64;
        let host = s.block_host_ns.load(Ordering::Relaxed) as f64;
        let lat = (s.latency_ns.load(Ordering::Relaxed) + s.device_latency_ns.load(Ordering::Relaxed)) as f64;
        let now_ns = s.epoch.elapsed().as_nanos() as f64;
        // Frames the device has consumed since the block started rendering,
        // minus what is still queued in the driver (output latency).
        let heard = (pos + (now_ns - host) * sr / 1e9 - lat * sr / 1e9).max(0.0);
        let heard_u = heard as u64;

        let idle = LayerPhase {
            active: false,
            phase: 0.0,
            cycle_phase: 0.0,
            since_click: 0.0,
            until_next: 0.0,
            pulse: 0,
            sub: 0,
            accent: AccentSpec::Normal,
            muted: false,
        };
        let h = h0.hist.lock().unwrap();
        let mut newest: Option<core::Event> = None;
        let mut layers: Vec<LayerPhase> = (0..MAX_LAYERS)
            .map(|i| {
                if !playing {
                    return idle;
                }
                let Some(q) = h.per_layer.get(i) else { return idle };
                // The click being heard: the latest one at or before `heard`.
                let Some(idx) = q.iter().rposition(|e| e.sample <= heard_u) else { return idle };
                let cur = q[idx];
                let next = match q.get(idx + 1) {
                    Some(n) => n.sample,
                    None => s.next[i].load(Ordering::Relaxed),
                };
                if next == u64::MAX {
                    return idle;
                }
                if newest.map_or(true, |n| cur.sample > n.sample) {
                    newest = Some(cur);
                }
                let prev = cur.sample as f64;
                let span = (next as f64 - prev).max(1.0);
                let phase = ((heard - prev) / span).clamp(0.0, 1.0);
                let (pulses, subdiv) = h
                    .shape
                    .get(cur.section as usize)
                    .and_then(|l| l.get(i))
                    .copied()
                    .unwrap_or((1, 1));
                let per = (pulses as u64 * subdiv as u64).max(1) as f64;
                let idx_in_cycle = (cur.pulse as u64 * subdiv as u64 + cur.sub as u64) as f64;
                LayerPhase {
                    active: true,
                    phase: phase as f32,
                    cycle_phase: (((idx_in_cycle + phase) / per).fract()) as f32,
                    since_click: ((heard - prev) / sr).max(0.0) as f32,
                    until_next: ((next as f64 - heard) / sr).max(0.0) as f32,
                    pulse: cur.pulse,
                    sub: cur.sub,
                    accent: accent_from_core(cur.accent),
                    muted: cur.muted,
                }
            })
            .collect();
        // Trailing unused layers are dropped: this is read every display
        // frame and each record costs a little to carry across the bridge.
        while layers.last().is_some_and(|l| !l.active) {
            layers.pop();
        }
        let (section, repeat, pass) = newest.map_or((0, 0, 0), |e| (e.section as u32, e.repeat, e.pass));
        let (bar, silent) = newest.map_or((0, false), |e| (e.bar, e.silent));
        TransportSnapshot {
            playing,
            sample_rate: self.sample_rate(),
            heard_sample: heard_u,
            output_latency_ms: (lat / 1e6) as f32,
            section,
            repeat,
            pass,
            bar,
            silent,
            layers,
        }
    }
}

impl Drop for MetronomeEngine {
    fn drop(&mut self) { host().post(Msg::MStop); }
}
