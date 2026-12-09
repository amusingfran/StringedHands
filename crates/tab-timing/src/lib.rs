//! Playback order and time map. "Which beat sounds at t = 42.3 s?" is a binary search here.

mod order;
pub use order::playback_order;

use gp_format::{Song, TempoChange, TPQ};

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PlayedBar {
    /// Index into `Song::master_bars`.
    pub master: usize,
    pub start_tick: u64,
    pub ticks: u32,
    pub start_sec: f64,
    pub secs: f64,
}

/// Tempo segments of one master bar: (tick offset, bpm at offset, bpm at next offset or same if step).
#[derive(Debug, Clone)]
struct Segment { from: u32, to: u32, bpm0: f64, bpm1: f64 }

fn seg_secs(s: &Segment, upto: u32) -> f64 {
    let len = (upto.min(s.to) - s.from) as f64;
    if len <= 0.0 {
        return 0.0;
    }
    let total = (s.to - s.from) as f64;
    let b1 = s.bpm0 + (s.bpm1 - s.bpm0) * len / total;
    if (b1 - s.bpm0).abs() < 1e-9 {
        len * 60.0 / (TPQ as f64 * s.bpm0)
    } else {
        // ∫ 60 / (TPQ · bpm(x)) dx with bpm linear in ticks.
        60.0 / TPQ as f64 * len / (b1 - s.bpm0) * (b1 / s.bpm0).ln()
    }
}

#[derive(Debug, Clone)]
pub struct TimeMap {
    pub bars: Vec<PlayedBar>,
    segments: Vec<Vec<Segment>>, // per master bar
    pub total_secs: f64,
    pub total_ticks: u64,
}

/// bpm in effect at (bar, frac) in score order, honouring linear ramps.
fn tempo_at(tempos: &[TempoChange], bar_ticks: &[u32], bar: usize, frac: f64) -> f64 {
    let key = (bar, frac);
    let k = tempos.iter().rposition(|t| (t.bar, t.position) <= key).unwrap_or(0);
    let t = tempos[k];
    match tempos.get(k + 1) {
        Some(next) if t.linear => {
            let abs = |b: usize, f: f64| bar_ticks[..b.min(bar_ticks.len())].iter().map(|&x| x as f64).sum::<f64>() + f * bar_ticks.get(b).copied().unwrap_or(0) as f64;
            let (a, z, x) = (abs(t.bar, t.position), abs(next.bar, next.position), abs(bar, frac));
            if z > a { t.bpm + (next.bpm - t.bpm) * ((x - a) / (z - a)).clamp(0.0, 1.0) } else { t.bpm }
        }
        _ => t.bpm,
    }
}

impl TimeMap {
    pub fn new(song: &Song) -> TimeMap {
        let bar_ticks: Vec<u32> = song.master_bars.iter().map(|m| m.ticks()).collect();
        let segments: Vec<Vec<Segment>> = bar_ticks
            .iter()
            .enumerate()
            .map(|(bi, &len)| {
                let mut cuts: Vec<u32> = vec![0];
                cuts.extend(song.tempos.iter().filter(|t| t.bar == bi && t.position > 0.0).map(|t| (t.position * len as f64).round() as u32));
                cuts.push(len);
                cuts.sort();
                cuts.dedup();
                cuts.windows(2)
                    .map(|w| {
                        let f = |x: u32| x as f64 / len.max(1) as f64;
                        let bpm0 = tempo_at(&song.tempos, &bar_ticks, bi, f(w[0]));
                        // Value just before the end of the segment (a step change at w[1] belongs to the next one).
                        let bpm1 = tempo_at(&song.tempos, &bar_ticks, bi, f(w[1]) - 1e-9);
                        Segment { from: w[0], to: w[1], bpm0, bpm1 }
                    })
                    .collect()
            })
            .collect();
        let mut bars = Vec::new();
        let (mut tick, mut sec) = (0u64, 0.0f64);
        for m in playback_order(&song.master_bars) {
            let ticks = bar_ticks[m];
            let secs: f64 = segments[m].iter().map(|s| seg_secs(s, s.to)).sum();
            bars.push(PlayedBar { master: m, start_tick: tick, ticks, start_sec: sec, secs });
            tick += ticks as u64;
            sec += secs;
        }
        TimeMap { bars, segments, total_secs: sec, total_ticks: tick }
    }

    /// Seconds from the start for a tick offset inside played bar `idx`.
    pub fn seconds_at(&self, idx: usize, tick_in_bar: u32) -> f64 {
        let b = &self.bars[idx];
        b.start_sec + self.segments[b.master].iter().map(|s| if tick_in_bar > s.from { seg_secs(s, tick_in_bar) } else { 0.0 }).sum::<f64>()
    }

    /// Played bar and tick offset sounding at `sec` (clamped to the song).
    pub fn locate(&self, sec: f64) -> (usize, u32) {
        if self.bars.is_empty() {
            return (0, 0);
        }
        let idx = self.bars.partition_point(|b| b.start_sec <= sec).saturating_sub(1);
        let b = &self.bars[idx];
        // Bisection on the monotonic seconds_at: a bar has few tempo segments, 32 steps is plenty.
        let (mut lo, mut hi) = (0u32, b.ticks);
        while hi - lo > 1 {
            let mid = (lo + hi) / 2;
            if self.seconds_at(idx, mid) <= sec { lo = mid } else { hi = mid }
        }
        (idx, if self.seconds_at(idx, hi) <= sec { hi.min(b.ticks) } else { lo })
    }
}
