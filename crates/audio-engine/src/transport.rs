//! The real-time half: everything reachable from `Transport::render` is allocation-, lock- and I/O-free.
//! The control thread talks to it through an `rtrb` queue and reads the position from atomics.
//!
//! This is the *song* transport: tab synth + song click. The free-standing metronome (Polymeter) is a
//! separate source with its own state and never follows this one (ORCHESTRATION decision 17).

use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::Arc;

use metronome_engine::sounds::SoundBank;
use rtrb::{Consumer, Producer};

use crate::instrument::{Instrument, MAX_BLOCK};
use crate::schedule::{Score, MAX_TRACKS};

pub enum Command {
    /// Swap in a new score (built and boxed on the control thread). Stops and rewinds.
    Load(Box<Score>),
    /// Swap the instrument (built on the control thread), keeping position and play state.
    Instrument(Box<Instrument>),
    Play,
    Pause,
    /// Jump to a sample position of the current score.
    Seek(u64),
    SynthGain(f32),
    ClickGain(f32),
    Mute { track: u8, muted: bool },
    /// Track volume, 0…1 (1 = as written).
    Volume { track: u8, gain: f32 },
    /// Loop [start, end) in score samples; `None` clears.
    Loop(Option<(u64, u64)>),
}

/// Objects handed back so the audio thread never frees memory.
pub enum Garbage {
    Score(Box<Score>),
    Instrument(Box<Instrument>),
}

/// Transport state for the UI. Relaxed atomics: a recent view is enough, never a lock.
#[derive(Default)]
pub struct Shared {
    /// Sample position of the next frame to render, in score samples.
    pub position: AtomicU64,
    pub playing: AtomicBool,
    /// Callback → speaker delay reported by the driver, nanoseconds.
    pub latency_ns: AtomicU64,
    pub stream_error: AtomicBool,
    pub sample_rate: AtomicU32,
    /// Set when playback reached the end of the score.
    pub finished: AtomicBool,
    /// Diagnostics, reset by the control thread: callbacks seen, callbacks that arrived later than
    /// 1.5× their own buffer length after the previous one (a likely dropout), the longest render
    /// time and the longest buffer, in nanoseconds and frames.
    pub callbacks: AtomicU64,
    pub late_callbacks: AtomicU64,
    pub max_render_ns: AtomicU64,
    pub max_frames: AtomicU64,
    pub last_callback_ns: AtomicU64,
}

const CLICK_VOICES: usize = 8;

#[derive(Clone, Copy)]
struct ClickVoice { sound: u8, pos: usize, active: bool }

pub struct Transport {
    score: Option<Box<Score>>,
    instrument: Box<Instrument>,
    bank: SoundBank,
    clicks: [ClickVoice; CLICK_VOICES],
    pos: u64,
    note_i: usize,
    click_i: usize,
    off_i: usize,
    playing: bool,
    synth_gain: f32,
    click_gain: f32,
    muted: [bool; MAX_TRACKS],
    volumes: [f32; MAX_TRACKS],
    looping: Option<(u64, u64)>,
    /// Declicker: the last frame sent out, and an offset that carries it smoothly to zero after a
    /// cut (seek, loop wrap, pause, load), so a jump in the signal never reaches the speaker as a click.
    last: [f32; 2],
    declick: [f32; 2],
    declick_decay: f32,
    commands: Consumer<Command>,
    garbage: Producer<Garbage>,
    shared: Arc<Shared>,
}

impl Transport {
    pub fn new(sample_rate: u32, commands: Consumer<Command>, garbage: Producer<Garbage>, shared: Arc<Shared>) -> Transport {
        shared.sample_rate.store(sample_rate, Ordering::Relaxed);
        Transport {
            score: None,
            instrument: Box::new(Instrument::pluck(sample_rate)),
            bank: SoundBank::new(sample_rate),
            clicks: [ClickVoice { sound: 0, pos: 0, active: false }; CLICK_VOICES],
            pos: 0,
            note_i: 0,
            click_i: 0,
            off_i: 0,
            playing: false,
            synth_gain: 1.0,
            click_gain: 0.0,
            muted: [false; MAX_TRACKS],
            volumes: [1.0; MAX_TRACKS],
            looping: None,
            last: [0.0; 2],
            declick: [0.0; 2],
            // About 4 ms to fall by e^-1.
            declick_decay: (-1.0 / (0.004 * sample_rate as f32)).exp(),
            commands,
            garbage,
            shared,
        }
    }

    fn trash(&mut self, g: Garbage) {
        // A full garbage queue must not make us free memory here: leak instead (never seen in practice).
        if let Err(rtrb::PushError::Full(g)) = self.garbage.push(g) {
            std::mem::forget(g);
        }
    }

    /// Everything sounding stops at once: hand the last output to the declicker.
    fn cut(&mut self) {
        self.declick = self.last;
    }

    fn seek(&mut self, sample: u64) {
        self.cut();
        self.pos = sample;
        if let Some(s) = &self.score {
            self.note_i = s.first_note_at(sample);
            self.click_i = s.first_click_at(sample);
            self.off_i = s.first_off_at(sample);
        }
        self.instrument.all_off();
        self.clicks.iter_mut().for_each(|c| c.active = false);
    }

    /// A track that owns its MIDI channels sets the channels' volume (GM default 100), so held notes
    /// follow the slider at once; tracks sharing a channel scale their notes' velocity instead.
    fn apply_volumes(&mut self) {
        let Some(s) = self.score.as_deref() else { return };
        for (ch, owner) in s.owners.iter().enumerate() {
            let g = owner.map_or(1.0, |t| self.volumes.get(t as usize).copied().unwrap_or(1.0));
            self.instrument.controller(ch as u8, 7, (100.0 * g).round().clamp(0.0, 127.0) as u8);
        }
    }

    /// Velocity factor for a note of `track` on `channel`.
    fn note_gain(&self, track: u8, channel: u8) -> f32 {
        let owned = self.score.as_deref().is_some_and(|s| s.owners.get(channel as usize).copied().flatten() == Some(track));
        let soundfont = matches!(*self.instrument, Instrument::SoundFont(_));
        if owned && soundfont { 1.0 } else { self.volumes.get(track as usize).copied().unwrap_or(1.0) }
    }

    fn drain(&mut self) {
        while let Ok(cmd) = self.commands.pop() {
            match cmd {
                Command::Load(s) => {
                    self.instrument.programs(&s.programs);
                    if let Some(old) = self.score.replace(s) {
                        self.trash(Garbage::Score(old));
                    }
                    self.playing = false;
                    self.looping = None;
                    self.seek(0);
                    self.apply_volumes();
                }
                Command::Instrument(mut i) => {
                    i.set_gain(self.synth_gain);
                    if let Some(s) = &self.score {
                        i.programs(&s.programs);
                    }
                    let old = std::mem::replace(&mut self.instrument, i);
                    self.trash(Garbage::Instrument(old));
                    let p = self.pos;
                    self.seek(p);
                    self.apply_volumes();
                }
                Command::Play => {
                    self.playing = self.score.is_some();
                    self.shared.finished.store(false, Ordering::Relaxed);
                }
                Command::Pause => {
                    self.playing = false;
                    self.cut();
                    self.instrument.all_off();
                }
                Command::Seek(s) => self.seek(s),
                Command::SynthGain(g) => {
                    self.synth_gain = g;
                    self.instrument.set_gain(g);
                }
                Command::ClickGain(g) => self.click_gain = g,
                Command::Mute { track, muted } => {
                    if let Some(m) = self.muted.get_mut(track as usize) {
                        *m = muted;
                    }
                }
                Command::Volume { track, gain } => {
                    if let Some(v) = self.volumes.get_mut(track as usize) {
                        *v = gain.clamp(0.0, 1.5);
                    }
                    self.apply_volumes();
                }
                Command::Loop(l) => self.looping = l.filter(|(a, b)| b > a),
            }
        }
    }

    fn mix(&mut self, out: &mut [f32]) {
        self.instrument.render_add(out);
        let g = self.click_gain;
        if g > 0.0 {
            for c in self.clicks.iter_mut().filter(|c| c.active) {
                let s = self.bank.get(c.sound);
                for frame in out.chunks_exact_mut(2) {
                    let Some(&x) = s.get(c.pos) else {
                        c.active = false;
                        break;
                    };
                    frame[0] += x * g;
                    frame[1] += x * g;
                    c.pos += 1;
                }
            }
        }
    }

    /// Play events in [pos, pos + frames) into `out`, splitting exactly at each event.
    fn play_span(&mut self, out: &mut [f32]) {
        let frames = out.len() / 2;
        let end = self.pos + frames as u64;
        let mut cursor = 0usize;
        loop {
            let Some(score) = self.score.as_deref() else { break };
            let next = |at: Option<u64>| at.filter(|&a| a < end);
            let n = next(score.notes.get(self.note_i).map(|e| e.at));
            let c = next(score.clicks.get(self.click_i).map(|e| e.at));
            let o = next(score.offs.get(self.off_i).map(|e| e.at));
            let Some(at) = [n, c, o].into_iter().flatten().min() else { break };
            let off = (at.saturating_sub(self.pos) as usize).clamp(cursor, frames);
            self.mix(&mut out[cursor * 2..off * 2]);
            cursor = off;
            let score = self.score.as_deref().unwrap();
            while let Some(e) = score.offs.get(self.off_i).filter(|e| e.at <= at) {
                self.instrument.note_off(e.channel, e.pitch);
                self.off_i += 1;
            }
            while let Some(e) = score.notes.get(self.note_i).filter(|e| e.at <= at) {
                if !self.muted.get(e.track as usize).copied().unwrap_or(false) {
                    let v = e.velocity * self.note_gain(e.track, e.channel);
                    if v > 0.004 {
                        self.instrument.note_on(e.channel, e.pitch, v, e.len, e.damp, e.track);
                    }
                }
                self.note_i += 1;
            }
            while let Some(e) = score.clicks.get(self.click_i).filter(|e| e.at <= at) {
                if let Some(slot) = self.clicks.iter_mut().find(|c| !c.active) {
                    *slot = ClickVoice { sound: if e.accent { 0 } else { 1 }, pos: 0, active: true };
                }
                self.click_i += 1;
            }
        }
        self.mix(&mut out[cursor * 2..]);
        self.pos = end;
    }

    /// Add the declicker's decaying offset to `out` and remember its last frame.
    fn finish_span(&mut self, out: &mut [f32]) {
        if self.declick[0] != 0.0 || self.declick[1] != 0.0 {
            let k = self.declick_decay;
            for f in out.chunks_exact_mut(2) {
                f[0] += self.declick[0];
                f[1] += self.declick[1];
                self.declick[0] *= k;
                self.declick[1] *= k;
            }
            if self.declick[0].abs() < 1e-6 && self.declick[1].abs() < 1e-6 {
                self.declick = [0.0; 2];
            }
        }
        if out.len() >= 2 {
            self.last = [out[out.len() - 2], out[out.len() - 1]];
        }
    }

    /// Render `out.len() / 2` stereo frames (interleaved), overwriting `out`.
    pub fn render(&mut self, out: &mut [f32]) {
        self.drain();
        out.fill(0.0);
        let mut done = 0usize;
        let frames = out.len() / 2;
        while done < frames {
            let mut n = (frames - done).min(MAX_BLOCK);
            if !self.playing {
                // Let releases and clicks finish after a pause.
                self.mix(&mut out[done * 2..(done + n) * 2]);
                self.finish_span(&mut out[done * 2..(done + n) * 2]);
                done += n;
                continue;
            }
            if let Some((a, b)) = self.looping {
                // Before the loop: play normally into it. At or past its end: wrap.
                if self.pos >= b {
                    self.seek(a);
                }
                n = n.min((b - self.pos) as usize);
            }
            self.play_span(&mut out[done * 2..(done + n) * 2]);
            self.finish_span(&mut out[done * 2..(done + n) * 2]);
            done += n;
            if let Some((a, b)) = self.looping {
                if self.pos >= b {
                    self.seek(a);
                }
            }
            let total = self.score.as_ref().map_or(0, |s| s.total_samples);
            if self.looping.is_none() && self.pos >= total + self.shared.sample_rate.load(Ordering::Relaxed) as u64 {
                self.playing = false;
                self.shared.finished.store(true, Ordering::Relaxed);
            }
        }
        self.shared.position.store(self.pos, Ordering::Relaxed);
        self.shared.playing.store(self.playing, Ordering::Relaxed);
    }
}
