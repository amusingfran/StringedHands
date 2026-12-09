//! The real-time half of the engine. Everything reachable from
//! `Mixer::render` is allocation-free, lock-free and I/O-free.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::Instant;

use metronome_core::{Event, Sequencer};
use rtrb::{Consumer, Producer};

use crate::sounds::SoundBank;

pub const MAX_VOICES: usize = 64;
pub const MAX_LAYERS: usize = 16;
/// 1.0 in the 32.32 fixed point used for the clock step.
pub const ONE_FP: u64 = 1 << 32;

/// Messages from the control thread to the audio thread.
pub enum Command {
    /// Start playing from beat 0 at the next sample the audio thread renders.
    Play(Box<Sequencer>),
    /// Swap in an edited program, continuing from the current musical
    /// position (beat phase preserved across tempo/layer changes).
    Retarget(Box<Sequencer>),
    Stop,
    MasterGain(f32),
    LayerMute { layer: u8, muted: bool },
    LayerGain { layer: u8, gain: f32 },
}

/// Things sent back to the control thread: finished objects to free (so the
/// audio thread never calls `free`) and click notifications for the UI.
pub enum Report {
    Garbage(Box<Sequencer>),
}

/// Transport state published by the audio thread for UI animation. All
/// fields are relaxed atomics: the UI only needs a recent, self-consistent
/// enough view, never a lock.
pub struct Shared {
    /// Timeline position (in nominal-rate samples) at the start of the block
    /// that began at `block_host_ns`. With clock discipline on this follows
    /// real time, not the device's own slightly-off sample clock.
    pub position: AtomicU64,
    /// Timeline samples advanced per device frame, 32.32 fixed point. Set by
    /// the control thread; `ONE_FP` = follow the device clock as is.
    pub step_fp: AtomicU64,
    /// Seqlock-protected clock reading for the control thread: device frames
    /// rendered, timeline position (32.32) and host time at one block start.
    pub clock_seq: AtomicU64,
    pub clock_dev: AtomicU64,
    pub clock_pos_fp_hi: AtomicU64,
    pub clock_pos_fp_lo: AtomicU64,
    pub clock_host_ns: AtomicU64,
    /// Nanoseconds since `epoch` at the start of the latest callback.
    pub block_host_ns: AtomicU64,
    /// Driver-reported delay from callback to sound leaving the device.
    pub latency_ns: AtomicU64,
    pub playing: AtomicBool,
    /// Extra output delay beyond the I/O buffer (device + safety offset +
    /// stream latency), set by the control thread from the HAL.
    pub device_latency_ns: AtomicU64,
    /// Frames in the most recent callback.
    pub buffer_frames: AtomicU64,
    /// Callbacks that arrived much later than one buffer after the previous
    /// one (the device glitched or the system stalled).
    pub late_callbacks: AtomicU64,
    /// Longest gap between two callbacks, in nanoseconds.
    pub max_gap_ns: AtomicU64,
    /// Set by the stream error callback; the control thread rebuilds.
    pub stream_error: AtomicBool,
    /// Last click start per layer (stream samples).
    pub prev: [AtomicU64; MAX_LAYERS],
    /// Next pending click per layer (stream samples; u64::MAX = none).
    pub next: [AtomicU64; MAX_LAYERS],
    pub epoch: Instant,
}

impl Shared {
    pub fn new() -> Shared {
        Shared {
            position: AtomicU64::new(0),
            step_fp: AtomicU64::new(ONE_FP),
            clock_seq: AtomicU64::new(0),
            clock_dev: AtomicU64::new(0),
            clock_pos_fp_hi: AtomicU64::new(0),
            clock_pos_fp_lo: AtomicU64::new(0),
            clock_host_ns: AtomicU64::new(0),
            block_host_ns: AtomicU64::new(0),
            latency_ns: AtomicU64::new(0),
            playing: AtomicBool::new(false),
            device_latency_ns: AtomicU64::new(0),
            buffer_frames: AtomicU64::new(0),
            late_callbacks: AtomicU64::new(0),
            max_gap_ns: AtomicU64::new(0),
            stream_error: AtomicBool::new(false),
            prev: std::array::from_fn(|_| AtomicU64::new(0)),
            next: std::array::from_fn(|_| AtomicU64::new(u64::MAX)),
            epoch: Instant::now(),
        }
    }
}

/// One reading of the audio clock against the host clock.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct ClockReading {
    /// Device frames rendered so far.
    pub dev: u64,
    /// Timeline position in nominal-rate samples (fractional).
    pub pos: f64,
    pub host_ns: u64,
}

impl Shared {
    /// A consistent clock reading (never blocks the audio thread).
    pub fn clock(&self) -> ClockReading {
        loop {
            let a = self.clock_seq.load(Ordering::Acquire);
            if a & 1 == 0 {
                let dev = self.clock_dev.load(Ordering::Relaxed);
                let hi = self.clock_pos_fp_hi.load(Ordering::Relaxed);
                let lo = self.clock_pos_fp_lo.load(Ordering::Relaxed);
                let host_ns = self.clock_host_ns.load(Ordering::Relaxed);
                if self.clock_seq.load(Ordering::Acquire) == a {
                    let pos = hi as f64 + lo as f64 / ONE_FP as f64;
                    return ClockReading { dev, pos, host_ns };
                }
            }
            std::hint::spin_loop();
        }
    }
}

impl Default for Shared {
    fn default() -> Self {
        Self::new()
    }
}

#[derive(Clone, Copy)]
struct Voice {
    sound: u8,
    pos: usize,
    gl: f32,
    gr: f32,
    active: bool,
}

const IDLE: Voice = Voice { sound: 0, pos: 0, gl: 0.0, gr: 0.0, active: false };

pub struct Mixer {
    bank: SoundBank,
    voices: [Voice; MAX_VOICES],
    seq: Option<Box<Sequencer>>,
    /// Timeline position (nominal-rate samples) of the next frame to render:
    /// whole part and 32-bit fraction.
    pos: u64,
    frac: u64,
    /// Device frames rendered.
    dev: u64,
    master: f32,
    layer_muted: [bool; MAX_LAYERS],
    layer_gain: [f32; MAX_LAYERS],
    commands: Consumer<Command>,
    garbage: Producer<Report>,
    clicks: Producer<Event>,
    shared: Arc<Shared>,
    sample_rate: u32,
    /// Host time of the previous callback (0 = none yet).
    last_host_ns: u64,
}

impl Mixer {
    pub fn new(
        sample_rate: u32,
        commands: Consumer<Command>,
        garbage: Producer<Report>,
        clicks: Producer<Event>,
        shared: Arc<Shared>,
    ) -> Mixer {
        Mixer {
            bank: SoundBank::new(sample_rate),
            voices: [IDLE; MAX_VOICES],
            seq: None,
            pos: 0,
            frac: 0,
            dev: 0,
            master: 0.8,
            layer_muted: [false; MAX_LAYERS],
            layer_gain: [1.0; MAX_LAYERS],
            commands,
            garbage,
            clicks,
            shared,
            sample_rate,
            last_host_ns: 0,
        }
    }

    pub fn position(&self) -> u64 {
        self.pos
    }

    fn drain_commands(&mut self) {
        while let Ok(cmd) = self.commands.pop() {
            match cmd {
                Command::Play(mut s) => {
                    s.restart_at(self.pos);
                    if let Some(old) = self.seq.replace(s) {
                        // If the queue is full we leak rather than free here.
                        if let Err(rtrb::PushError::Full(Report::Garbage(b))) =
                            self.garbage.push(Report::Garbage(old))
                        {
                            core::mem::forget(b);
                        }
                    }
                }
                Command::Retarget(mut s) => {
                    match self.seq.as_deref() {
                        Some(old) => s.retarget_from(old, self.pos),
                        None => s.restart_at(self.pos),
                    }
                    if let Some(old) = self.seq.replace(s) {
                        if let Err(rtrb::PushError::Full(Report::Garbage(b))) =
                            self.garbage.push(Report::Garbage(old))
                        {
                            core::mem::forget(b);
                        }
                    }
                }
                Command::Stop => {
                    if let Some(old) = self.seq.take() {
                        if let Err(rtrb::PushError::Full(Report::Garbage(b))) =
                            self.garbage.push(Report::Garbage(old))
                        {
                            core::mem::forget(b);
                        }
                    }
                }
                Command::MasterGain(g) => self.master = g.clamp(0.0, 1.0),
                Command::LayerMute { layer, muted } => {
                    if let Some(m) = self.layer_muted.get_mut(layer as usize) {
                        *m = muted;
                    }
                }
                Command::LayerGain { layer, gain } => {
                    if let Some(g) = self.layer_gain.get_mut(layer as usize) {
                        *g = gain.clamp(0.0, 1.0);
                    }
                }
            }
        }
    }

    fn start_voice(&mut self, e: &Event) {
        let li = (e.layer as usize).min(MAX_LAYERS - 1);
        if e.muted || self.layer_muted[li] || e.gain <= 0.0 {
            return;
        }
        let g = e.gain * self.layer_gain[li];
        // Constant-power pan.
        let a = (e.pan.clamp(-1.0, 1.0) + 1.0) * core::f32::consts::FRAC_PI_4;
        let v = Voice { sound: e.sound.0, pos: 0, gl: g * a.cos(), gr: g * a.sin(), active: true };
        // Free slot, else steal the voice that has played the longest.
        let slot = self.voices.iter().position(|x| !x.active).unwrap_or_else(|| {
            self.voices
                .iter()
                .enumerate()
                .max_by_key(|(_, x)| x.pos)
                .map(|(i, _)| i)
                .unwrap_or(0)
        });
        self.voices[slot] = v;
    }

    /// Mix active voices into `out[..frames*2]` (additive, interleaved L/R).
    fn mix(&mut self, out: &mut [f32]) {
        for v in self.voices.iter_mut().filter(|v| v.active) {
            let s = self.bank.get(v.sound);
            let n = (out.len() / 2).min(s.len() - v.pos);
            for i in 0..n {
                let x = s[v.pos + i];
                out[2 * i] += x * v.gl;
                out[2 * i + 1] += x * v.gr;
            }
            v.pos += n;
            if v.pos >= s.len() {
                v.active = false;
            }
        }
    }

    /// Render `out.len()/2` stereo frames (interleaved), overwriting `out`.
    pub fn render(&mut self, out: &mut [f32]) {
        let host = self.shared.epoch.elapsed().as_nanos() as u64;
        self.render_at(out, host);
    }

    /// As `render`, with the host time (nanoseconds since `Shared::epoch`) of
    /// this block as reported by the audio driver.
    pub fn render_at(&mut self, out: &mut [f32], host: u64) {
        self.drain_commands();
        out.fill(0.0);
        let frames = out.len() / 2;
        // The timeline advances `step` samples per device frame. Positions are
        // kept in exact fixed point, so the step never accumulates error.
        let step = self.shared.step_fp.load(Ordering::Relaxed).clamp(ONE_FP - ONE_FP / 64, ONE_FP + ONE_FP / 64) as u128;
        let start = self.pos;
        let start_fp = ((start as u128) << 32) | self.frac as u128;
        let end_fp = start_fp + frames as u128 * step;
        let end = (end_fp >> 32) as u64;
        let mut cursor = 0usize;

        while let Some(seq) = self.seq.as_mut() {
            let Some(e) = seq.next_event(end) else { break };
            // First device frame at which the timeline has reached the event.
            let ahead = ((e.sample as u128) << 32).saturating_sub(start_fp);
            let off = (ahead.div_ceil(step) as usize).min(frames).max(cursor);
            self.mix_range(out, cursor, off);
            cursor = off;
            if !e.silent {
                self.start_voice(&e);
            }
            let _ = self.clicks.push(e);
            if let Some(p) = self.shared.prev.get(e.layer as usize) {
                p.store(e.sample, Ordering::Relaxed);
            }
        }
        self.mix_range(out, cursor, frames);

        // Publish transport state for the UI (relaxed; no locks).
        self.shared.position.store(start, Ordering::Relaxed);
        self.shared.block_host_ns.store(host, Ordering::Relaxed);
        self.shared.buffer_frames.store(frames as u64, Ordering::Relaxed);
        // Clock reading for the control thread (seqlock: odd = being written).
        self.shared.clock_seq.fetch_add(1, Ordering::AcqRel);
        self.shared.clock_dev.store(self.dev, Ordering::Relaxed);
        self.shared.clock_pos_fp_hi.store(start, Ordering::Relaxed);
        self.shared.clock_pos_fp_lo.store(self.frac, Ordering::Relaxed);
        self.shared.clock_host_ns.store(host, Ordering::Relaxed);
        self.shared.clock_seq.fetch_add(1, Ordering::AcqRel);
        // Health: a callback arriving more than two buffers (+5 ms) after the
        // previous one means audio was interrupted.
        if self.last_host_ns != 0 {
            let gap = host.saturating_sub(self.last_host_ns);
            let buf_ns = frames as u64 * 1_000_000_000 / self.sample_rate.max(1) as u64;
            if gap > 2 * buf_ns + 5_000_000 {
                self.shared.late_callbacks.fetch_add(1, Ordering::Relaxed);
            }
            if gap > self.shared.max_gap_ns.load(Ordering::Relaxed) {
                self.shared.max_gap_ns.store(gap, Ordering::Relaxed);
            }
        }
        self.last_host_ns = host;
        // A program that ran to its end (not looping) is no longer playing.
        let playing = self.seq.as_ref().is_some_and(|s| !s.is_finished());
        self.shared.playing.store(playing, Ordering::Relaxed);
        let mut pend = [u64::MAX; MAX_LAYERS];
        if let Some(seq) = self.seq.as_ref() {
            seq.pending(&mut pend);
        }
        for (a, v) in self.shared.next.iter().zip(pend) {
            a.store(v, Ordering::Relaxed);
        }

        let m = self.master;
        for x in out.iter_mut() {
            *x = (*x * m).clamp(-1.0, 1.0);
        }
        self.pos = end;
        self.frac = (end_fp & 0xFFFF_FFFF) as u64;
        self.dev += frames as u64;
    }

    fn mix_range(&mut self, out: &mut [f32], from: usize, to: usize) {
        if to > from {
            self.mix(&mut out[2 * from..2 * to]);
        }
    }
}
