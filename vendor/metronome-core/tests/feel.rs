//! Swing, humanize, drawn patterns and the disappearing click.

use std::sync::Arc;

use metronome_core::*;

const SR: u32 = 48_000;

fn one(layer: Layer, beats: u128, bpm_milli: u32) -> Program {
    let mut s = Section::new(Tempo::Constant(bpm_milli), Ratio::int(beats));
    s.layers.push(layer);
    Program::new(vec![s], true)
}

fn events(p: Program, seconds: u64) -> Vec<Event> {
    let tl = Arc::new(Timeline::new(p, SR).unwrap());
    events_until(&tl, 0, seconds * SR as u64)
}

#[test]
fn swing_delays_only_the_weak_subdivision_and_never_drifts() {
    // 120 BPM, eighths: a beat is 24000 samples, a straight eighth 12000.
    for (swing, off) in [(500u16, 12_000u64), (667, 16_008), (750, 18_000)] {
        let mut l = Layer::new(4, Ratio::int(4));
        l.subdiv = 2;
        l.swing = swing;
        let ev = events(one(l, 4, 120_000), 600);
        assert!(ev.len() > 2000);
        for (i, e) in ev.iter().enumerate() {
            let beat = (i / 2) as u64;
            let want = beat * 24_000 + if i % 2 == 1 { off } else { 0 };
            assert_eq!(e.sample, want, "swing {swing}, click {i}");
        }
    }
}

#[test]
fn swing_pairs_sixteenths_and_ignores_odd_subdivisions() {
    let mut l = Layer::new(4, Ratio::int(4));
    l.subdiv = 4;
    l.swing = 750;
    let ev = events(one(l, 4, 120_000), 4);
    // Sixteenth = 6000; pairs are 12000 long, second click at 75 %.
    let got: Vec<u64> = ev.iter().take(5).map(|e| e.sample).collect();
    assert_eq!(got, [0, 9_000, 12_000, 21_000, 24_000]);

    let mut l = Layer::new(4, Ratio::int(4));
    l.subdiv = 3;
    l.swing = 750;
    let ev = events(one(l, 4, 120_000), 4);
    let got: Vec<u64> = ev.iter().take(4).map(|e| e.sample).collect();
    assert_eq!(got, [0, 8_000, 16_000, 24_000]);
}

#[test]
fn humanize_stays_within_its_limit_and_around_the_grid() {
    for amount in [50u16, 150, 250] {
        let mut l = Layer::new(4, Ratio::int(4));
        l.subdiv = 2;
        l.humanize = amount;
        let mut p = one(l, 4, 120_000);
        p.seed = 7;
        // One hour: displacement is relative to the grid, so the last click
        // is as close to it as the first.
        let ev = events(p, 3600);
        let limit = 12_000.0 * amount as f64 / 1000.0;
        let (mut worst, mut sum, mut moved) = (0.0f64, 0.0f64, 0usize);
        for (i, e) in ev.iter().enumerate() {
            let d = e.sample as f64 - (i as u64 * 12_000) as f64;
            if i % 8 == 0 {
                assert_eq!(d, 0.0, "bar downbeat is anchored");
            }
            worst = worst.max(d.abs());
            sum += d;
            moved += (d != 0.0) as usize;
        }
        assert!(worst <= limit + 1.0, "amount {amount}: worst {worst} > {limit}");
        assert!(worst > limit * 0.6, "amount {amount}: displacement is used ({worst})");
        assert!(moved > ev.len() / 2);
        // No bias: the mean displacement is a tiny fraction of the limit.
        assert!((sum / ev.len() as f64).abs() < limit * 0.03, "mean {}", sum / ev.len() as f64);
        // Order is kept.
        assert!(ev.windows(2).all(|w| w[0].sample < w[1].sample));
    }
}

#[test]
fn humanize_is_repeatable_per_seed_and_differs_between_seeds() {
    let build = |seed| {
        let mut l = Layer::new(4, Ratio::int(4));
        l.humanize = 200;
        let mut p = one(l, 4, 100_000);
        p.seed = seed;
        events(p, 60).iter().map(|e| e.sample).collect::<Vec<_>>()
    };
    assert_eq!(build(1), build(1));
    assert_ne!(build(1), build(2));
}

#[test]
fn humanize_with_full_swing_never_reorders_clicks() {
    let mut l = Layer::new(5, Ratio::int(4));
    l.subdiv = 4;
    l.swing = 750;
    l.humanize = 250;
    let ev = events(one(l, 4, 233_000), 300);
    assert!(ev.windows(2).all(|w| w[0].sample < w[1].sample));
}

#[test]
fn drawn_pattern_sets_the_level_of_every_click() {
    let mut l = Layer::new(2, Ratio::int(2));
    l.subdiv = 3;
    l.pattern = vec![Accent::Strong, Accent::Silent, Accent::Normal, Accent::Normal, Accent::Strong, Accent::Silent];
    let ev = events(one(l.clone(), 2, 120_000), 10);
    for (i, e) in ev.iter().enumerate() {
        assert_eq!(e.accent, l.pattern[i % 6]);
        assert_eq!(e.gain, l.pattern[i % 6].gain());
    }
}

#[test]
fn disappearing_click_mutes_whole_bars_and_returns_on_the_grid() {
    // 2 bars on, 3 bars off, 4/4 at 120 with a 3-pulse layer against it.
    let mut s = Section::new(Tempo::Constant(120_000), Ratio::int(4));
    s.layers.push(Layer::new(4, Ratio::int(4)));
    s.layers.push(Layer::new(3, Ratio::int(4)));
    let mut p = Program::new(vec![s], true);
    let plain = events(p.clone(), 120);
    p.gap = Some(Gap { play: 2, mute: 3 });
    let gapped = events(p, 120);
    assert_eq!(plain.len(), gapped.len());
    for (a, b) in plain.iter().zip(&gapped) {
        // Same instants with or without the gap: time keeps running.
        assert_eq!(a.sample, b.sample);
        let bar = b.sample / (4 * 24_000);
        assert_eq!(b.bar, bar);
        assert_eq!(b.silent, bar % 5 >= 2, "bar {bar}");
        assert!(!a.silent);
    }
}

#[test]
fn bars_count_across_sections_with_different_bar_lengths() {
    let mut a = Section::new(Tempo::Constant(120_000), Ratio::int(4));
    a.layers.push(Layer::new(4, Ratio::int(4)));
    a.repeats = 2;
    let mut b = Section::new(Tempo::Constant(120_000), Ratio::int(6));
    b.bar = Ratio::int(3);
    b.layers.push(Layer::new(6, Ratio::int(6)));
    let ev = events(Program::new(vec![a, b], true), 30);
    // Pass = 2 bars of 4 + 2 bars of 3 = 4 bars, 14 beats.
    for e in &ev {
        let beat = e.sample / 24_000;
        let (pass, r) = (beat / 14, beat % 14);
        let bar = if r < 8 { r / 4 } else { 2 + (r - 8) / 3 };
        assert_eq!(e.bar, pass * 4 + bar, "beat {beat}");
    }
}

#[test]
fn out_of_range_feel_is_rejected() {
    let mut l = Layer::new(4, Ratio::int(4));
    l.swing = 800;
    assert!(Timeline::new(one(l, 4, 120_000), SR).is_err());
    let mut l = Layer::new(4, Ratio::int(4));
    l.humanize = 251;
    assert!(Timeline::new(one(l, 4, 120_000), SR).is_err());
    let mut p = one(Layer::new(4, Ratio::int(4)), 4, 120_000);
    p.gap = Some(Gap { play: 0, mute: 2 });
    assert!(Timeline::new(p, SR).is_err());
}
