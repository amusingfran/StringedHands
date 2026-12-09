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

/// The two MIDI channels of track `t` (normal, muted), skipping the drum channel 9.
pub fn channels_for(t: usize) -> (u8, u8) {
    let ch = |i: usize| -> u8 { let i = i % 15; (if i >= 9 { i + 1 } else { i }) as u8 };
    (ch(2 * t), ch(2 * t + 1))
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
                if tracks.is_some_and(|ts| !ts.contains(&ti)) || track.percussion {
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
                            let (damp, len_s) = if fx.dead {
                                (0.05, 0.05)
                            } else if fx.palm_mute {
                                (0.25, off - on)
                            } else if fx.let_ring {
                                (1.0, map.seconds_at(pi, pb.ticks) - on + 1.0)
                            } else {
                                (1.0, off - on)
                            };
                            let (normal, muted) = channels_for(ti);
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
        let programs = song
            .tracks
            .iter()
            .enumerate()
            .take(MAX_TRACKS)
            .flat_map(|(ti, t)| {
                let (n, m) = channels_for(ti);
                [(n, t.program.min(127)), (m, MUTED_GUITAR)]
            })
            .collect();
        Score { sample_rate, notes, clicks, offs, programs, total_samples: to_samples(map.total_secs) }
    }

    /// Index of the first event at or after `sample`.
    pub fn first_note_at(&self, sample: u64) -> usize { self.notes.partition_point(|e| e.at < sample) }
    pub fn first_click_at(&self, sample: u64) -> usize { self.clicks.partition_point(|e| e.at < sample) }
    pub fn first_off_at(&self, sample: u64) -> usize { self.offs.partition_point(|e| e.at < sample) }
}
