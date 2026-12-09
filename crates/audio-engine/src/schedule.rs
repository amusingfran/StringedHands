//! Song + time map → sample-stamped events. Runs on the control thread (allocates freely).

use gp_format::{Song, TPQ};
use tab_timing::TimeMap;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct NoteEvent {
    pub at: u64,
    /// Samples until note-off.
    pub len: u64,
    pub pitch: u8,
    pub velocity: f32,
    pub track: u8,
    /// MIDI channel (SoundFont instruments): the track's own, or its muted-guitar twin.
    pub channel: u8,
    /// Decay time scale: 1.0 normal, lower for palm mute / dead notes.
    pub damp: f32,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ClickEvent {
    pub at: u64,
    /// Downbeat of a bar.
    pub accent: bool,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct OffEvent {
    pub at: u64,
    pub channel: u8,
    pub pitch: u8,
}

/// GM program for palm-muted and dead notes.
pub const MUTED_GUITAR: u8 = 28;

/// General MIDI's drum channel (channel 10, counted from 1).
pub const DRUMS: u8 = 9;

fn is_guitar(program: u8) -> bool { (24..=31).contains(&program) }

/// (normal, muted) MIDI channel per track. Drums share channel 9. Every other track gets a channel of
/// its own while the 15 last; a guitar that palm-mutes also gets a twin for the muted sound if one is
/// left. Past 15 instruments, tracks with the same program share a channel, then any channel is reused.
pub fn assign_channels(song: &Song) -> Vec<(u8, u8)> {
    let mut free: Vec<u8> = (0..16).filter(|&c| c != DRUMS).collect();
    free.reverse();
    let n = song.tracks.len().min(MAX_TRACKS);
    let mut out = vec![(0u8, 0u8); n];
    let mut taken: Vec<(u8, u8)> = Vec::new(); // (program, channel)
    for (ti, t) in song.tracks.iter().take(n).enumerate() {
        if t.percussion {
            out[ti] = (DRUMS, DRUMS);
            continue;
        }
        let ch = free.pop().unwrap_or_else(|| {
            taken.iter().find(|(p, _)| *p == t.program).map(|&(_, c)| c).unwrap_or_else(|| taken[ti % taken.len()].1)
        });
        taken.push((t.program, ch));
        out[ti] = (ch, ch);
    }
    for (ti, t) in song.tracks.iter().take(n).enumerate() {
        let mutes = t.bars.iter().flat_map(|b| &b.voices).flat_map(|v| &v.beats).flat_map(|b| &b.notes)
            .any(|x| x.effects.palm_mute || x.effects.dead);
        if !t.percussion && is_guitar(t.program) && mutes {
            if let Some(c) = free.pop() {
                out[ti].1 = c;
            }
        }
    }
    out
}

/// Everything the audio thread needs to play a song, built once and swapped in whole.
#[derive(Debug, Clone, Default)]
pub struct Score {
    pub sample_rate: u32,
    /// Sorted by `at`.
    pub notes: Vec<NoteEvent>,
    /// Sorted by `at`.
    pub clicks: Vec<ClickEvent>,
    /// Sorted by `at`. Only SoundFont instruments use them.
    pub offs: Vec<OffEvent>,
    /// (channel, GM program) to set before playing.
    pub programs: Vec<(u8, u8)>,
    /// The one track that plays on each MIDI channel, if only one does: its volume can be the channel's.
    pub owners: [Option<u8>; 16],
    pub total_samples: u64,
}

pub const MAX_TRACKS: usize = 32;

impl Score {
    /// `tracks`: which tracks sound (None = all).
    pub fn build(song: &Song, map: &TimeMap, sample_rate: u32, tracks: Option<&[usize]>) -> Score {
        let sr = sample_rate as f64;
        let to_samples = |s: f64| (s * sr).round() as u64;
        let mut notes = Vec::new();
        let mut clicks = Vec::new();
        let chans = assign_channels(song);
        for (pi, pb) in map.bars.iter().enumerate() {
            let mb = &song.master_bars[pb.master];
            // Click on every beat of the time signature (denominator unit; compound meters later).
            let beat_ticks = TPQ * 4 / mb.time_sig.1.max(1) as u32;
            let mut t = 0;
            while t < pb.ticks {
                clicks.push(ClickEvent { at: to_samples(map.seconds_at(pi, t)), accent: t == 0 });
                t += beat_ticks;
            }
            for (ti, track) in song.tracks.iter().enumerate().take(MAX_TRACKS) {
                if tracks.is_some_and(|ts| !ts.contains(&ti)) {
                    continue;
                }
                let Some(bar) = track.bars.get(pb.master) else { continue };
                for voice in &bar.voices {
                    let mut tick = 0u32;
                    for beat in &voice.beats {
                        if beat.grace {
                            continue; // grace notes take no time; rendered from Fase 1 on
                        }
                        let d = beat.duration.ticks();
                        let on = map.seconds_at(pi, tick.min(pb.ticks));
                        let off = map.seconds_at(pi, (tick + d).min(pb.ticks));
                        for n in &beat.notes {
                            let Some(pitch) = track.pitch(n) else { continue };
                            if n.tie_destination {
                                // Extend the sounding note on this string instead of re-attacking.
                                if let Some(prev) = notes.iter_mut().rev().take(64).find(|e: &&mut NoteEvent| e.track == ti as u8 && e.pitch == pitch) {
                                    prev.len = to_samples(off).saturating_sub(prev.at);
                                }
                                continue;
                            }
                            let fx = &n.effects;
                            if track.percussion {
                                let velocity = if fx.accent { 1.0 } else { 0.8 };
                                notes.push(NoteEvent { at: to_samples(on), len: to_samples(0.25), pitch, velocity, track: ti as u8, channel: DRUMS, damp: 1.0 });
                                continue;
                            }
                            let (damp, len_s) = if fx.dead {
                                (0.05, 0.05)
                            } else if fx.palm_mute {
                                (0.25, off - on)
                            } else if fx.let_ring {
                                (1.0, map.seconds_at(pi, pb.ticks) - on + 1.0)
                            } else {
                                (1.0, off - on)
                            };
                            let (normal, muted) = chans[ti];
                            let channel = if fx.palm_mute || fx.dead { muted } else { normal };
                            let velocity = if fx.accent { 1.0 } else if fx.hammer_destination { 0.6 } else { 0.8 };
                            notes.push(NoteEvent { at: to_samples(on), len: to_samples(len_s).max(1), pitch, velocity, track: ti as u8, channel, damp });
                        }
                        tick += d;
                    }
                }
            }
        }
        notes.sort_by_key(|e| e.at);
        clicks.sort_by_key(|e| e.at);
        let mut offs: Vec<OffEvent> = notes.iter().map(|n| OffEvent { at: n.at + n.len, channel: n.channel, pitch: n.pitch }).collect();
        offs.sort_by_key(|e| e.at);
        let mut programs = Vec::new();
        let mut owners: [Option<u8>; 16] = [None; 16];
        let mut shared = [false; 16];
        for (ti, t) in song.tracks.iter().enumerate().take(MAX_TRACKS) {
            let (n, m) = chans[ti];
            if !t.percussion {
                programs.push((n, t.program.min(127)));
                if m != n {
                    programs.push((m, MUTED_GUITAR));
                }
            }
            for c in if m != n { vec![n, m] } else { vec![n] } {
                let c = c as usize;
                match owners[c] {
                    Some(o) if o as usize != ti => shared[c] = true,
                    _ => owners[c] = Some(ti as u8),
                }
            }
        }
        for c in 0..16 {
            if shared[c] {
                owners[c] = None;
            }
        }
        Score { sample_rate, notes, clicks, offs, programs, owners, total_samples: to_samples(map.total_secs) }
    }

    /// Index of the first event at or after `sample`.
    pub fn first_note_at(&self, sample: u64) -> usize { self.notes.partition_point(|e| e.at < sample) }
    pub fn first_click_at(&self, sample: u64) -> usize { self.clicks.partition_point(|e| e.at < sample) }
    pub fn first_off_at(&self, sample: u64) -> usize { self.offs.partition_point(|e| e.at < sample) }
}
