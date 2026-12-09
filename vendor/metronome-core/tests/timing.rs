//! Offline timing verification. The reference positions below are computed
//! independently with plain integer math, not by calling the sequencer code.

use std::sync::Arc;

use metronome_core::*;

const SR: u32 = 48_000;

fn tl(p: Program) -> Arc<Timeline> {
    Arc::new(Timeline::new(p, SR).expect("valid program"))
}

/// round-half-up(num/den) with u128 math.
fn rdiv(num: u128, den: u128) -> u128 {
    (2 * num + den) / (2 * den)
}

fn one_layer(m: u32, pulses: u32, span: u128) -> Program {
    let mut s = Section::new(Tempo::Constant(m), Ratio::int(span));
    s.layers.push(Layer::new(pulses, Ratio::int(span)));
    Program::new(vec![s], true)
}

#[test]
fn quarter_notes_at_120_land_every_24000_samples() {
    let t = tl(Program::simple(120_000, 4));
    let ev = events_until(&t, 0, 10 * SR as u64);
    assert_eq!(ev.len(), 20);
    for (i, e) in ev.iter().enumerate() {
        assert_eq!(e.sample, 24_000 * i as u64);
        assert_eq!(e.accent, if i % 4 == 0 { Accent::Strong } else { Accent::Normal });
    }
}

#[test]
fn awkward_tempo_matches_exact_rounding() {
    // 127.123 BPM: samples/beat is not an integer; every event must be the
    // correctly rounded exact value, not an accumulation.
    let m = 127_123u32;
    let t = tl(Program::simple(m, 4));
    let ev = events_until(&t, 0, 600 * SR as u64);
    assert!(ev.len() > 1000);
    for (n, e) in ev.iter().enumerate() {
        let exact = rdiv(n as u128 * 60_000 * SR as u128, m as u128);
        assert_eq!(e.sample as u128, exact, "event {n}");
    }
}

#[test]
fn polyrhythm_3_against_4_shares_downbeats_and_is_exact() {
    // 3 pulses vs 4 pulses across the same 4-beat bar at 100 BPM.
    let mut s = Section::new(Tempo::Constant(100_000), Ratio::int(4));
    s.layers.push(Layer::new(3, Ratio::int(4)));
    s.layers.push(Layer::new(4, Ratio::int(4)));
    let t = tl(Program::new(vec![s], true));
    let ev = events_until(&t, 0, 60 * SR as u64);
    let l0: Vec<_> = ev.iter().filter(|e| e.layer == 0).collect();
    let l1: Vec<_> = ev.iter().filter(|e| e.layer == 1).collect();
    for (n, e) in l0.iter().enumerate() {
        // pulse n at beat 4n/3 → samples = 4n/3 * 60*SR/100
        assert_eq!(e.sample as u128, rdiv(4 * n as u128 * 60 * SR as u128, 3 * 100));
    }
    for (n, e) in l1.iter().enumerate() {
        assert_eq!(e.sample as u128, rdiv(n as u128 * 60 * SR as u128, 100));
    }
    // Downbeats coincide every bar (4 beats = 115200 samples).
    for bar in 0..5u64 {
        let a = l0.iter().find(|e| e.pulse == 0 && e.repeat == 0 && e.pass == bar).unwrap();
        let b = l1.iter().find(|e| e.pulse == 0 && e.pass == bar).unwrap();
        assert_eq!(a.sample, b.sample);
        assert_eq!(a.sample, bar * 115_200);
    }
}

#[test]
fn seven_against_eleven_for_eight_hours_has_zero_drift() {
    // 7 vs 11 over a 4-beat bar at an ugly tempo, simulated for 8 hours of
    // audio. Check the *last* events against closed-form positions.
    let m = 133_337u32;
    let mut s = Section::new(Tempo::Constant(m), Ratio::int(4));
    s.layers.push(Layer::new(7, Ratio::int(4)));
    s.layers.push(Layer::new(11, Ratio::int(4)));
    let t = tl(Program::new(vec![s], true));

    let end = 8 * 3600 * SR as u64;
    let mut seq = Sequencer::new(t, 0);
    let (mut c7, mut c11) = (0u128, 0u128);
    let (mut last7, mut last11) = (0u64, 0u64);
    let mut prev = 0u64;
    while let Some(e) = seq.next_event(end) {
        assert!(e.sample >= prev, "events must be ordered");
        prev = e.sample;
        let (denom, count, last) = if e.layer == 0 { (7u128, &mut c7, &mut last7) } else { (11u128, &mut c11, &mut last11) };
        let exact = rdiv(4 * *count * 60_000 * SR as u128, denom * m as u128);
        assert_eq!(e.sample as u128, exact, "layer {} click {}", e.layer, *count);
        *count += 1;
        *last = e.sample;
    }
    // 8 h * 133.337 BPM = 64 001.8 beats = 16 000 bars -> 7 and 11 clicks per bar.
    assert!(c7 > 112_000 && c11 > 176_000, "ran the whole 8 hours ({c7}, {c11})");
    assert!(last7 > end - SR as u64 && last11 > end - SR as u64);
}

#[test]
fn looped_program_places_passes_by_multiplication() {
    // Two sections whose lengths are not whole samples at 48k. Over many
    // passes the pass origin must equal pass * exact_total, rounded once.
    let m1 = 117_777u32;
    let m2 = 91_313u32;
    let mut a = Section::new(Tempo::Constant(m1), Ratio::int(3));
    a.layers.push(Layer::new(3, Ratio::int(3)));
    let mut b = Section::new(Tempo::Constant(m2), Ratio::int(5));
    b.layers.push(Layer::new(5, Ratio::int(5)));
    b.repeats = 2;
    let t = tl(Program::new(vec![a, b], true));

    // pass length in samples = 3*60000*SR/m1 + 2*5*60000*SR/m2 (exact rational)
    let (n1, d1) = (3 * 60_000 * SR as u128, m1 as u128);
    let (n2, d2) = (10 * 60_000 * SR as u128, m2 as u128);
    let pass_num = n1 * d2 + n2 * d1;
    let pass_den = d1 * d2;

    let ev = events_until(&t, 0, 3600 * SR as u64);
    let mut checked = 0;
    for e in ev.iter().filter(|e| e.section == 0 && e.pulse == 0) {
        let exact = rdiv(e.pass as u128 * pass_num, pass_den);
        assert_eq!(e.sample as u128, exact, "pass {}", e.pass);
        checked += 1;
    }
    assert!(checked > 200);
}

#[test]
fn subdivisions_and_start_offset() {
    let mut s = Section::new(Tempo::Constant(60_000), Ratio::int(2));
    let mut l = Layer::new(2, Ratio::int(2));
    l.subdiv = 3; // triplets
    s.layers.push(l);
    let t = tl(Program::new(vec![s], true));
    let ev = events_until(&t, 1000, 1000 + 2 * SR as u64);
    assert_eq!(ev.len(), 6);
    // 60 BPM = 48000 samples/beat; a triplet = 16000 samples.
    for (i, e) in ev.iter().enumerate() {
        assert_eq!(e.sample, 1000 + 16_000 * i as u64);
        assert_eq!(e.sub, (i % 3) as u32);
        assert_eq!(e.pulse, (i / 3) as u32);
    }
    assert_eq!(ev[0].accent, Accent::Strong);
    assert_eq!(ev[1].accent, Accent::Ghost);
}

#[test]
fn polymeter_3_and_4_realign_after_12_beats() {
    // Same beat unit, different bar lengths: 3-beat bar vs 4-beat bar.
    let mut s = Section::new(Tempo::Constant(120_000), Ratio::int(12));
    s.layers.push(Layer::new(3, Ratio::int(3)));
    s.layers.push(Layer::new(4, Ratio::int(4)));
    let t = tl(Program::new(vec![s], false));
    let ev = events_until(&t, 0, 20 * SR as u64);
    let downs: Vec<_> = ev.iter().filter(|e| e.pulse == 0).map(|e| (e.layer, e.sample)).collect();
    // 3-beat downbeats at 0,3,6,9; 4-beat at 0,4,8 (beats), 24000 samples each.
    assert_eq!(
        downs,
        vec![(0, 0), (1, 0), (0, 72_000), (1, 96_000), (0, 144_000), (1, 192_000), (0, 216_000)]
    );
    // Non-looping program ends after 12 beats.
    assert_eq!(ev.iter().map(|e| e.sample).max().unwrap() < 12 * 24_000, true);
}

#[test]
fn tempo_ramp_hits_endpoints_and_is_monotonic() {
    // 60 -> 120 BPM over 8 beats. Closed form: t = 60*L/d * ln(1 + d*b/(L*b0)).
    let mut s = Section::new(Tempo::Ramp { from: 60_000, to: 120_000 }, Ratio::int(8));
    s.layers.push(Layer::new(8, Ratio::int(8)));
    s.repeats = 3;
    let t = tl(Program::new(vec![s], false));
    let ev = events_until(&t, 0, 600 * SR as u64);
    assert_eq!(ev.len(), 24);
    let len = (60.0 * 8.0 / 60.0 * (1.0f64 + 60.0 * 8.0 / (8.0 * 60.0)).ln() * SR as f64).round() as u64;
    // beat 1 of the first repeat is at 60 BPM start: about 1 s (slightly less as it speeds up)
    assert!(ev[1].sample < SR as u64 && ev[1].sample > SR as u64 * 9 / 10);
    for rep in 0..3u64 {
        assert_eq!(ev[(rep * 8) as usize].sample, rep * len, "repeat {rep} origin");
    }
    for w in ev.windows(2) {
        assert!(w[1].sample >= w[0].sample);
    }
    // Intervals shrink through the ramp.
    let first = ev[1].sample - ev[0].sample;
    let last = ev[7].sample - ev[6].sample;
    assert!(last < first);
}

#[test]
fn validation_rejects_bad_programs() {
    let bad = |p: Program| Timeline::new(p, SR).unwrap_err();
    assert_eq!(bad(Program::new(vec![], false)), ProgramError::NoSections);

    let mut s = Section::new(Tempo::Constant(120_000), Ratio::int(4));
    assert_eq!(bad(Program::new(vec![s.clone()], true)), ProgramError::NoLayers);

    s.layers.push(Layer::new(4, Ratio::int(4)));
    s.tempo = Tempo::Constant(10);
    assert!(matches!(bad(Program::new(vec![s.clone()], true)), ProgramError::Tempo { .. }));

    s.tempo = Tempo::Constant(120_000);
    s.repeats = 0;
    assert!(matches!(bad(Program::new(vec![s.clone()], true)), ProgramError::Repeats { .. }));

    s.repeats = 1;
    s.layers[0].subdiv = 64;
    s.layers[0].pulses = 1024;
    assert!(matches!(bad(Program::new(vec![s], true)), ProgramError::TooDense { .. }));

    assert_eq!(Timeline::new(Program::simple(120_000, 4), 100).unwrap_err(), ProgramError::SampleRate);
}

#[test]
fn single_pulse_layers_and_muting_flags() {
    let mut s = Section::new(Tempo::Constant(120_000), Ratio::new(1, 2).unwrap());
    let mut l = Layer::new(1, Ratio::new(1, 2).unwrap());
    l.muted = true;
    s.layers.push(l);
    let t = tl(Program::new(vec![s], true));
    let ev = events_until(&t, 0, SR as u64);
    assert_eq!(ev.len(), 4); // half-beat bar at 120 BPM = 0.25 s
    assert!(ev.iter().all(|e| e.muted && e.accent == Accent::Strong));
}

#[test]
fn one_layer_helper_is_consistent() {
    let t = tl(one_layer(90_000, 6, 6));
    let ev = events_until(&t, 0, 12 * SR as u64);
    // 90 BPM = 32000 samples/beat
    assert_eq!(ev[3].sample, 96_000);
}

// ---- live retargeting -------------------------------------------------

fn poly_prog(m: u32) -> Program {
    let mut s = Section::new(Tempo::Constant(m), Ratio::int(4));
    s.layers.push(Layer::new(3, Ratio::int(4)));
    s.layers.push(Layer::new(4, Ratio::int(4)));
    Program::new(vec![s], true)
}

#[test]
fn position_at_reports_beat_within_bar() {
    let t = tl(poly_prog(120_000)); // 24000 samples per beat
    let mut seq = Sequencer::new(t, 0);
    while seq.next_event(60_000).is_some() {}
    let p = seq.position_at(60_000).unwrap();
    assert_eq!((p.pass, p.section, p.repeat), (0, 0, 0));
    assert_eq!(p.beat, Ratio::new(5, 2).unwrap()); // 60000/24000 = 2.5 beats
    // Looks ahead several bars, then asks about an earlier instant.
    let mut seq = Sequencer::new(tl(poly_prog(120_000)), 0);
    while seq.next_event(10 * 96_000).is_some() {}
    let p = seq.position_at(3 * 96_000 + 24_000).unwrap();
    assert_eq!(p.pass, 3);
    assert_eq!(p.beat, Ratio::ONE);
}

#[test]
fn tempo_change_mid_bar_keeps_phase_and_lands_on_now() {
    let old = tl(poly_prog(120_000));
    let mut a = Sequencer::new(old, 0);
    let now = 60_000u64; // beat 2.5 of the bar
    while a.next_event(now).is_some() {}

    // Double the tempo. 240 BPM => 12000 samples per beat.
    let new = tl(poly_prog(240_000));
    let mut b = Sequencer::new(new, 0);
    b.retarget_from(&a, now);
    let ev: Vec<_> = std::iter::from_fn(|| b.next_event(now + 48_000)).collect();

    // Remaining clicks in the 4-beat bar after beat 2.5:
    //   layer0 (3 pulses): pulse at beat 8/3 = 2.667 -> now + 0.1667 beat
    //   layer1 (4 pulses): pulse at beat 3          -> now + 0.5 beat
    // then the next downbeat of both at beat 4      -> now + 1.5 beats.
    let l0: Vec<_> = ev.iter().filter(|e| e.layer == 0).map(|e| e.sample).collect();
    let l1: Vec<_> = ev.iter().filter(|e| e.layer == 1).map(|e| e.sample).collect();
    assert_eq!(l0[0], now + 2_000); // (8/3 - 5/2) * 12000
    assert_eq!(l1[0], now + 6_000); // (3 - 5/2) * 12000
    assert_eq!(l0[1], now + 18_000); // downbeat of next bar: 1.5 beats
    assert_eq!(l1[1], now + 18_000);
    assert_eq!(ev.iter().find(|e| e.sample == now + 18_000).unwrap().pulse, 0);
    for w in ev.windows(2) {
        assert!(w[1].sample >= w[0].sample);
    }
    assert!(ev.iter().all(|e| e.sample >= now));
}

#[test]
fn retarget_from_identical_program_is_a_no_op() {
    let t = tl(poly_prog(133_333));
    let baseline = events_until(&t, 0, 20 * SR as u64);
    let mut a = Sequencer::new(t.clone(), 0);
    let now = 7 * SR as u64 + 123;
    let mut got: Vec<Event> = std::iter::from_fn(|| a.next_event(now)).collect();
    let mut b = Sequencer::new(t, 0);
    b.retarget_from(&a, now);
    got.extend(std::iter::from_fn(|| b.next_event(20 * SR as u64)));
    let g: Vec<_> = got.iter().map(|e| (e.sample, e.layer, e.pulse)).collect();
    let w: Vec<_> = baseline.iter().map(|e| (e.sample, e.layer, e.pulse)).collect();
    // Same tempo => same absolute positions, within rounding of one sample
    // (the resume point itself is derived from a fractional beat).
    assert_eq!(g.len(), w.len());
    for (x, y) in g.iter().zip(&w) {
        assert_eq!((x.1, x.2), (y.1, y.2));
        assert!(x.0.abs_diff(y.0) <= 1, "{x:?} vs {y:?}");
    }
}

#[test]
fn retarget_across_a_ramp_section_stays_monotonic() {
    let mut s = Section::new(Tempo::Ramp { from: 60_000, to: 180_000 }, Ratio::int(8));
    s.layers.push(Layer::new(8, Ratio::int(8)));
    let p = Program::new(vec![s], true);
    let t = tl(p.clone());
    let mut a = Sequencer::new(t, 0);
    let now = 4 * SR as u64;
    while a.next_event(now).is_some() {}
    let pos = a.position_at(now).unwrap();
    assert!(pos.beat > Ratio::ONE && pos.beat < Ratio::int(8));
    let mut b = Sequencer::new(tl(p), 0);
    b.retarget_from(&a, now);
    let ev: Vec<_> = std::iter::from_fn(|| b.next_event(now + 10 * SR as u64)).collect();
    assert!(ev.len() > 8);
    assert!(ev.windows(2).all(|w| w[1].sample >= w[0].sample));
    assert!(ev[0].sample >= now.saturating_sub(1));
}

/// Regression: after a non-looping program ended, `pending` (called from the
/// audio thread on every block) indexed past the last section and panicked.
#[test]
fn finished_program_can_still_be_queried() {
    let mut p = Program::simple(240_000, 4);
    p.looping = false;
    let tl = std::sync::Arc::new(Timeline::new(p, 48_000).unwrap());
    let mut seq = Sequencer::new(tl, 0);
    while seq.next_event(10 * 48_000).is_some() {}
    assert!(seq.is_finished());
    let mut out = [0u64; 16];
    seq.pending(&mut out);
    assert!(out.iter().all(|&v| v == u64::MAX));
    assert_eq!(seq.repeat_end_sample(), None);
    assert!(seq.position_at(48_000).is_none());
}
