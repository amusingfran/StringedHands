//! Decision 17: the metronome is a second source on the same stream, independent of the song.

use std::sync::Arc;

use assert_no_alloc::{assert_no_alloc, AllocDisabler};
use audio_engine::schedule::Score;
use audio_engine::transport::{Command, Shared, Transport};
use audio_engine::{metronome, MetroLink, Renderer};
use gp_format::{Bar, Beat, Duration, MasterBar, Note, NoteValue, Song, TempoChange, Track, Voice};
use metronome_core::{Program, Timeline};
use rtrb::{Producer, RingBuffer};

#[cfg(debug_assertions)]
#[global_allocator]
static A: AllocDisabler = AllocDisabler;

const SR: u32 = 48_000;

fn song() -> Song {
    let beat = Beat {
        duration: Duration { value: NoteValue::Quarter, dots: 0, tuplet: (1, 1) },
        notes: vec![Note { string: 0, fret: 5, ..Default::default() }],
        grace: false,
    };
    Song {
        master_bars: vec![MasterBar { time_sig: (4, 4), ..Default::default() }; 4],
        tempos: vec![TempoChange { bar: 0, position: 0.0, bpm: 100.0, linear: false }],
        tracks: vec![Track {
            name: "Gtr".into(),
            tuning: vec![40, 45, 50, 55, 59, 64],
            bars: vec![Bar { voices: vec![Voice { beats: vec![beat.clone(); 4] }] }; 4],
            ..Default::default()
        }],
        ..Default::default()
    }
}

struct Rig {
    r: Renderer,
    song: Producer<Command>,
    metro: MetroLink,
}

fn rig(with_song: bool) -> Rig {
    let (mut tx, rx) = RingBuffer::new(16);
    let (gtx, _grx) = RingBuffer::new(16);
    std::mem::forget(_grx); // garbage is never freed in these short tests
    let t = Transport::new(SR, rx, gtx, Arc::new(Shared::default()));
    let (mixer, metro) = metronome(SR, 0);
    if with_song {
        let s = song();
        let map = tab_timing::TimeMap::new(&s);
        tx.push(Command::Load(Box::new(Score::build(&s, &map, SR, None)))).ok().unwrap();
        tx.push(Command::Play).ok().unwrap();
    }
    Rig { r: Renderer::new(t, mixer), song: tx, metro }
}

fn click_120() -> Arc<Timeline> { Arc::new(Timeline::new(Program::simple(120_000, 4), SR).unwrap()) }

fn run(r: &mut Rig, frames: usize, block: usize) -> Vec<f32> {
    let mut out = vec![0.0f32; frames * 2];
    for (k, c) in out.chunks_mut(block * 2).enumerate() {
        r.r.render(c, 2, 0, (k * block) as u64 * 1_000_000_000 / SR as u64);
    }
    out
}

#[test]
fn both_sources_render_without_allocating() {
    let mut x = rig(true);
    let tl = click_120();
    x.metro.play(tl.clone()).unwrap();
    let mut buf = vec![0.0f32; 1024 * 2];
    for k in 0..300 {
        match k {
            50 => x.song.push(Command::Pause).ok().unwrap(),
            100 => x.metro.update(tl.clone()).unwrap(),
            150 => x.song.push(Command::Play).ok().unwrap(),
            200 => x.metro.stop().unwrap(),
            _ => {}
        }
        let n = [64, 256, 1024, 37][k % 4];
        assert_no_alloc(|| x.r.render(&mut buf[..n * 2], 2, 0, k as u64 * 1_000_000));
        x.metro.collect_garbage();
    }
}

#[test]
fn output_is_the_sum_of_two_independent_sources() {
    let frames = SR as usize * 3;
    let song_only = run(&mut rig(true), frames, 512);

    let mut m = rig(false);
    m.metro.set_master_gain(0.3).unwrap();
    m.metro.play(click_120()).unwrap();
    let metro_only = run(&mut m, frames, 512);

    let mut both = rig(true);
    both.metro.set_master_gain(0.3).unwrap();
    both.metro.play(click_120()).unwrap();
    let mixed = run(&mut both, frames, 512);

    assert!(song_only.iter().any(|x| x.abs() > 0.01));
    assert!(metro_only.iter().any(|x| x.abs() > 0.01));
    let mut worst = 0.0f32;
    for i in 0..mixed.len() {
        let want = (song_only[i] + metro_only[i]).clamp(-1.0, 1.0);
        worst = worst.max((mixed[i] - want).abs());
    }
    assert!(worst < 1e-6, "mixed differs from the sum by {worst}");
}

#[test]
fn metronome_clicks_land_on_its_own_grid_while_the_song_is_paused() {
    let mut x = rig(true);
    x.song.push(Command::Pause).ok().unwrap();
    x.metro.play(click_120()).unwrap();
    let out = run(&mut x, SR as usize * 2, 333);
    // 120 bpm: a click every 24 000 samples from 0.
    let mut starts = Vec::new();
    let mut quiet = usize::MAX;
    for (i, f) in out.chunks_exact(2).enumerate() {
        if f[0].abs() > 1e-4 {
            if quiet > 2000 {
                starts.push(i);
            }
            quiet = 0;
        } else {
            quiet = quiet.saturating_add(1);
        }
    }
    assert_eq!(&starts[..4], &[0, 24_000, 48_000, 72_000], "{starts:?}");
    let mut n = 0;
    while x.metro.poll_click().is_some() {
        n += 1;
    }
    assert!(n >= 4);
}

#[test]
fn song_state_does_not_reach_the_metronome_and_back() {
    // Stopping the metronome leaves the song bit-identical to a song rendered alone.
    let frames = SR as usize;
    let alone = run(&mut rig(true), frames, 256);
    let mut x = rig(true);
    x.metro.play(click_120()).unwrap();
    x.metro.stop().unwrap();
    let with_stopped_metro = run(&mut x, frames, 256);
    assert_eq!(alone, with_stopped_metro);
}
