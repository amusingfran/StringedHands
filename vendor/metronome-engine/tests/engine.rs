use std::sync::Arc;

use assert_no_alloc::{AllocDisabler, assert_no_alloc};
use metronome_core::*;
use metronome_engine::mixer::Shared;
use metronome_engine::{Command, Mixer, render_offline};
use rtrb::RingBuffer;

// Any allocation inside `assert_no_alloc` aborts the test.
#[global_allocator]
static A: AllocDisabler = AllocDisabler;

const SR: u32 = 48_000;

fn poly(m: u32, a: u32, b: u32) -> Arc<Timeline> {
    let mut s = Section::new(Tempo::Constant(m), Ratio::int(4));
    let mut l0 = Layer::new(a, Ratio::int(4));
    l0.pan = -0.7;
    let mut l1 = Layer::new(b, Ratio::int(4));
    l1.sound = SoundId(2);
    l1.sub_sound = SoundId(2);
    l1.pan = 0.7;
    s.layers.push(l0);
    s.layers.push(l1);
    Arc::new(Timeline::new(Program::new(vec![s], true), SR).unwrap())
}

#[test]
fn audio_is_bit_identical_for_any_block_size() {
    let tl = poly(131_313, 7, 5);
    let frames = 8 * SR as usize;
    let a = render_offline(&tl, frames, &[512]);
    let b = render_offline(&tl, frames, &[1]);
    let c = render_offline(&tl, frames, &[64, 333, 1024, 7, 4096, 129]);
    assert_eq!(a, b, "512 vs 1-frame blocks");
    assert_eq!(a, c, "512 vs irregular blocks");
    assert!(a.iter().any(|x| x.abs() > 0.1), "something was rendered");
}

#[test]
fn rendered_onsets_land_on_the_exact_scheduled_frame() {
    // A single non-overlapping layer so each onset is isolated.
    let mut s = Section::new(Tempo::Constant(97_531), Ratio::int(4));
    s.layers.push(Layer::new(4, Ratio::int(4)));
    let tl = Arc::new(Timeline::new(Program::new(vec![s], true), SR).unwrap());
    let frames = 30 * SR as usize;
    let out = render_offline(&tl, frames, &[480, 441, 1000]);
    let expected: Vec<u64> = events_until(&tl, 0, frames as u64).iter().map(|e| e.sample).collect();

    // Onset = first non-zero frame after >= 1000 silent frames.
    let mut onsets = Vec::new();
    let mut silent = 1000usize;
    for f in 0..frames {
        let nz = out[2 * f] != 0.0 || out[2 * f + 1] != 0.0;
        if nz && silent >= 1000 {
            onsets.push(f as u64);
        }
        silent = if nz { 0 } else { silent + 1 };
    }
    assert_eq!(onsets, expected);
}

#[test]
fn audio_thread_render_never_allocates() {
    let tl = poly(120_000, 11, 13);
    let (mut tx, rx) = RingBuffer::<Command>::new(64);
    let (garb_tx, _g) = RingBuffer::new(64);
    let (click_tx, mut click_rx) = RingBuffer::new(1 << 14);
    let mut mixer = Mixer::new(SR, rx, garb_tx, click_tx, Arc::new(Shared::new()));
    tx.push(Command::Play(Box::new(Sequencer::new(tl.clone(), 0)))).ok().unwrap();

    let mut buf = vec![0.0f32; 2 * 256];
    for i in 0..4000 {
        assert_no_alloc(|| mixer.render(&mut buf));
        while click_rx.pop().is_ok() {}
        if i == 1000 {
            tx.push(Command::LayerMute { layer: 1, muted: true }).ok().unwrap();
        }
        if i == 2000 {
            // Hot-swapping the sequencer must also be alloc/free-free.
            tx.push(Command::Play(Box::new(Sequencer::new(tl.clone(), 0)))).ok().unwrap();
        }
        if i == 3000 {
            // Live edit: retargeting walks the old sequencer's position.
            tx.push(Command::Retarget(Box::new(Sequencer::new(poly(97_000, 5, 9), 0)))).ok().unwrap();
        }
    }
}

#[test]
fn mute_silences_a_layer_without_moving_the_other() {
    let tl = poly(120_000, 4, 4);
    let (mut tx, rx) = RingBuffer::<Command>::new(8);
    let (g, _gr) = RingBuffer::new(8);
    let (c, mut cr) = RingBuffer::new(4096);
    let mut m = Mixer::new(SR, rx, g, c, Arc::new(Shared::new()));
    tx.push(Command::LayerMute { layer: 0, muted: true }).ok().unwrap();
    tx.push(Command::Play(Box::new(Sequencer::new(tl, 0)))).ok().unwrap();
    let mut buf = vec![0.0f32; 2 * SR as usize];
    m.render(&mut buf);
    // Layer 0 pans left (-0.7), layer 1 pans right: left must be quieter.
    let l: f32 = buf.iter().step_by(2).map(|x| x * x).sum();
    let r: f32 = buf.iter().skip(1).step_by(2).map(|x| x * x).sum();
    assert!(r > 0.0 && l < r * 0.5, "left {l} right {r}");
    // Events are still reported (so visuals keep running) for both layers.
    let mut seen = [0; 2];
    while let Ok(e) = cr.pop() {
        seen[e.layer as usize] += 1;
    }
    assert!(seen[0] > 0 && seen[1] > 0);
}

#[test]
fn finished_program_reports_not_playing() {
    use std::sync::atomic::Ordering;
    let (mut tx, rx) = rtrb::RingBuffer::new(8);
    let (g, _g) = rtrb::RingBuffer::new(8);
    let (c, _c) = rtrb::RingBuffer::new(4096);
    let shared = Arc::new(Shared::new());
    let mut m = Mixer::new(SR, rx, g, c, shared.clone());
    let mut prog = metronome_core::Program::simple(240_000, 4);
    prog.looping = false;
    let tl = Arc::new(metronome_core::Timeline::new(prog, SR).unwrap());
    tx.push(Command::Play(Box::new(metronome_core::Sequencer::new(tl, 0)))).ok().unwrap();
    let mut buf = vec![0.0f32; 1024];
    m.render(&mut buf);
    assert!(shared.playing.load(Ordering::Relaxed), "playing right after start");
    // One bar at 240 BPM is one second; render three.
    for _ in 0..(3 * SR as usize / 512) {
        m.render(&mut buf);
    }
    assert!(!shared.playing.load(Ordering::Relaxed), "a finished program must not report playing");
}
