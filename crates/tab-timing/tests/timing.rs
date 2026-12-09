use gp_format::{MasterBar, Song, TempoChange};
use proptest::prelude::*;
use tab_timing::TimeMap;

fn song(sigs: &[(u8, u8)], tempos: Vec<TempoChange>) -> Song {
    Song {
        master_bars: sigs.iter().map(|&s| MasterBar { time_sig: s, ..Default::default() }).collect(),
        tempos,
        ..Default::default()
    }
}

fn t(bar: usize, position: f64, bpm: f64, linear: bool) -> TempoChange {
    TempoChange { bar, position, bpm, linear }
}

#[test]
fn constant_tempo_four_four() {
    let m = TimeMap::new(&song(&[(4, 4); 10], vec![t(0, 0.0, 120.0, false)]));
    assert!((m.total_secs - 20.0).abs() < 1e-9); // 40 quarters at 120 bpm
    assert_eq!(m.locate(5.25), (2, 2400)); // bar 2 starts at 4 s; 1.25 s = 2.5 quarters
}

#[test]
fn step_change_mid_bar() {
    let m = TimeMap::new(&song(&[(4, 4); 2], vec![t(0, 0.0, 60.0, false), t(0, 0.5, 120.0, false)]));
    // bar 0: 2 quarters at 60 (2 s) + 2 at 120 (1 s); bar 1: 2 s.
    assert!((m.bars[0].secs - 3.0).abs() < 1e-9);
    assert!((m.total_secs - 5.0).abs() < 1e-9);
}

#[test]
fn linear_ramp_is_between_its_ends() {
    let m = TimeMap::new(&song(&[(4, 4); 3], vec![t(0, 0.0, 60.0, true), t(2, 0.0, 120.0, false)]));
    let ramp = m.bars[0].secs + m.bars[1].secs;
    // 8 quarters between 60 and 120 bpm: strictly between 4 s and 8 s; exact = 8·ln2 ≈ 5.545 s.
    assert!((ramp - 8.0 * 2f64.ln()).abs() < 1e-6, "{ramp}");
}

proptest! {
    #[test]
    fn locate_inverts_seconds_at(
        sigs in prop::collection::vec((1u8..13, prop::sample::select(vec![2u8, 4, 8, 16])), 1..20),
        bpms in prop::collection::vec((30.0f64..300.0, any::<bool>()), 1..5),
        probe in 0.0f64..1.0,
    ) {
        let n = sigs.len();
        let tempos = bpms.iter().enumerate().map(|(k, &(b, lin))| t((k * n / bpms.len()).min(n - 1), 0.0, b, lin)).collect::<Vec<_>>();
        let mut tempos = tempos; tempos.dedup_by_key(|x| x.bar);
        let m = TimeMap::new(&song(&sigs, tempos));
        // monotonic bar starts
        for w in m.bars.windows(2) { prop_assert!(w[1].start_sec > w[0].start_sec); }
        let sec = probe * m.total_secs;
        let (i, tick) = m.locate(sec);
        let back = m.seconds_at(i, tick);
        // within one tick of the target
        let one_tick = 60.0 / (960.0 * 30.0);
        prop_assert!(back <= sec + 1e-9 && sec - back <= one_tick + 1e-9, "sec {sec} back {back}");
    }
}
