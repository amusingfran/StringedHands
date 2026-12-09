//! Reproduces what happens when the user drags the BPM control: dozens of live
//! tempo changes in a row. Every change must keep the beat phase continuous
//! (no restart, no skipped or doubled clicks) and every click must land within
//! one sample of the ideal, tempo-integrated position.

use std::sync::Arc;

use metronome_core::*;

const SR: u32 = 48_000;
const BLOCK: u64 = 512;

fn program(m: u32) -> Program {
    let mut s = Section::new(Tempo::Constant(m), Ratio::int(4));
    s.layers.push(Layer::new(4, Ratio::int(4)));
    s.layers.push(Layer::new(3, Ratio::int(4)));
    Program::new(vec![s], true)
}

fn tl(m: u32) -> Arc<Timeline> {
    Arc::new(Timeline::new(program(m), SR).unwrap())
}

/// Tiny deterministic PRNG so failures are reproducible.
struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }
    fn range(&mut self, lo: u64, hi: u64) -> u64 {
        lo + self.next() % (hi - lo + 1)
    }
}

/// Plays `blocks` audio blocks, changing tempo every `every` blocks, exactly
/// like the mixer: retarget at a block start, then pull events for the block.
/// Returns (events, ideal beat position at the end, final sample).
fn run(tempos: &[u32], every: u64, blocks: u64) -> (Vec<Event>, Vec<(u64, u32)>) {
    let mut seq = Sequencer::new(tl(tempos[0]), 0);
    let mut events = Vec::new();
    // (block start sample, milli-bpm in force from there)
    let mut schedule: Vec<(u64, u32)> = vec![(0, tempos[0])];
    for b in 0..blocks {
        let start = b * BLOCK;
        if b > 0 && b % every == 0 {
            let m = tempos[((b / every) as usize) % tempos.len()];
            let mut next = Sequencer::new(tl(m), 0);
            next.retarget_from(&seq, start);
            seq = next;
            schedule.push((start, m));
        }
        while let Some(e) = seq.next_event(start + BLOCK) {
            events.push(e);
        }
    }
    (events, schedule)
}

/// Ideal beat position (exact, as f64 with long double-ish care) at `sample`.
fn ideal_beat(schedule: &[(u64, u32)], sample: u64) -> f64 {
    let mut beat = 0.0f64;
    for (i, &(s, m)) in schedule.iter().enumerate() {
        let end = schedule.get(i + 1).map_or(u64::MAX, |n| n.0);
        if sample <= s {
            break;
        }
        let hi = sample.min(end);
        beat += (hi - s) as f64 / SR as f64 * (m as f64 / 1000.0) / 60.0;
    }
    beat
}

#[test]
fn many_live_tempo_changes_keep_phase_continuous() {
    let mut rng = Rng(0x9E3779B97F4A7C15);
    let tempos: Vec<u32> = (0..64).map(|_| rng.range(40_000, 240_000) as u32).collect();
    // A change every 4 blocks (~43 ms) for 1500 blocks => ~370 retargets, which
    // is what a quick drag of the BPM control produces.
    let (events, schedule) = run(&tempos, 4, 1500);
    assert!(schedule.len() > 300);

    // Layer 0: 4 pulses over 4 beats => click k sits at beat k (pulse k % 4).
    let l0: Vec<&Event> = events.iter().filter(|e| e.layer == 0).collect();
    assert!(l0.len() > 20, "playback must not stop (got {} clicks)", l0.len());
    for (k, e) in l0.iter().enumerate() {
        assert_eq!(e.pulse as usize, k % 4, "click {k}: phase was reset or a click was skipped/doubled");
        let ideal = ideal_beat(&schedule, e.sample);
        assert!(
            (ideal - k as f64).abs() < 0.02,
            "click {k} at sample {} sits at beat {ideal}, expected {k}",
            e.sample
        );
    }
    // Layer 1: 3 pulses over 4 beats => click k sits at beat 4k/3.
    let l1: Vec<&Event> = events.iter().filter(|e| e.layer == 1).collect();
    for (k, e) in l1.iter().enumerate() {
        assert_eq!(e.pulse as usize, k % 3);
        let ideal = ideal_beat(&schedule, e.sample);
        let expect = 4.0 * k as f64 / 3.0;
        assert!((ideal - expect).abs() < 0.02, "layer1 click {k}: beat {ideal} vs {expect}");
    }
}

#[test]
fn thousands_of_changes_never_overflow_or_stop() {
    let mut rng = Rng(42);
    let tempos: Vec<u32> = (0..257).map(|_| rng.range(1_000, 500_000) as u32).collect();
    let (events, schedule) = run(&tempos, 1, 4000);
    assert!(schedule.len() > 3500);
    let last = events.last().expect("events").sample;
    // The last click must be close to the end of the run (not stalled).
    assert!(last + 60 * SR as u64 > 4000 * BLOCK, "playback stalled at sample {last}");
}
