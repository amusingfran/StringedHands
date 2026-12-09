//! Audio-thread rules: no allocation inside `Transport::render`, events land on exact samples.

use std::sync::Arc;

use assert_no_alloc::{assert_no_alloc, AllocDisabler};
use audio_engine::schedule::{ClickEvent, NoteEvent, Score};
use audio_engine::transport::{Command, Shared, Transport};
use audio_engine::render_offline;
use gp_format::{Bar, Beat, Duration, MasterBar, Note, NoteValue, Song, TempoChange, Track, Voice};
use rtrb::RingBuffer;

#[cfg(debug_assertions)]
#[global_allocator]
static A: AllocDisabler = AllocDisabler;

const SR: u32 = 48_000;

fn quarter_song(bars: usize, bpm: f64, fret: u8) -> Song {
    let beat = |f: u8| Beat {
        duration: Duration { value: NoteValue::Quarter, dots: 0, tuplet: (1, 1) },
        notes: vec![Note { string: 0, fret: f, ..Default::default() }],
        grace: false,
    };
    Song {
        master_bars: vec![MasterBar { time_sig: (4, 4), ..Default::default() }; bars],
        tempos: vec![TempoChange { bar: 0, position: 0.0, bpm, linear: false }],
        tracks: vec![Track {
            name: "Gtr".into(),
            tuning: vec![40, 45, 50, 55, 59, 64],
            bars: vec![Bar { voices: vec![Voice { beats: vec![beat(fret), beat(fret), beat(fret), beat(fret)] }] }; bars],
            ..Default::default()
        }],
        ..Default::default()
    }
}

fn onsets(stereo: &[f32], quiet: usize) -> Vec<usize> {
    let mut v = Vec::new();
    let mut zeros = quiet;
    for (i, f) in stereo.chunks_exact(2).enumerate() {
        if f[0] != 0.0 {
            if zeros >= quiet {
                v.push(i);
            }
            zeros = 0;
        } else {
            zeros += 1;
        }
    }
    v
}

#[test]
fn render_never_allocates() {
    let song = quarter_song(8, 140.0, 3);
    let map = tab_timing::TimeMap::new(&song);
    let score = Box::new(Score::build(&song, &map, SR, None));
    let second = Box::new(Score::build(&song, &map, SR, None));
    let (mut tx, rx) = RingBuffer::new(16);
    let (gtx, mut grx) = RingBuffer::new(4);
    let mut t = Transport::new(SR, rx, gtx, Arc::new(Shared::default()));
    let mut buf = vec![0.0f32; 1024 * 2];
    tx.push(Command::Load(score)).ok().unwrap();
    tx.push(Command::ClickGain(0.5)).ok().unwrap();
    tx.push(Command::Play).ok().unwrap();
    for k in 0..400 {
        if k == 100 {
            tx.push(Command::Seek(SR as u64 * 3)).ok().unwrap();
        }
        if k == 200 {
            tx.push(Command::Load(second.clone())).ok().unwrap();
            tx.push(Command::Play).ok().unwrap();
        }
        if k == 300 {
            tx.push(Command::Mute { track: 0, muted: true }).ok().unwrap();
        }
        let n = [64, 256, 1024, 37][k % 4];
        assert_no_alloc(|| t.render(&mut buf[..n * 2]));
        while grx.pop().is_ok() {} // freed here, on the "control thread"
    }
}

#[test]
fn clicks_land_on_exact_samples_for_any_block_size() {
    let song = quarter_song(4, 120.0, 0);
    let map = tab_timing::TimeMap::new(&song);
    let mut score = Score::build(&song, &map, SR, None);
    score.notes.clear();
    // 120 bpm, 4/4: one click every 0.5 s = 24 000 samples.
    let expected: Vec<usize> = (0..16).map(|k| k * 24_000).collect();
    for blocks in [&[64usize][..], &[512], &[37, 1024, 5, 256]] {
        let out = render_offline(score.clone(), 1.0, 16 * 24_000, blocks);
        assert_eq!(onsets(&out, 1000), expected, "blocks {blocks:?}");
    }
}

#[test]
fn notes_start_on_their_sample() {
    let score = Score {
        sample_rate: SR,
        notes: vec![NoteEvent { at: 12_345, len: 4_800, pitch: 52, velocity: 0.8, track: 0, channel: 0, damp: 1.0 }],
        clicks: vec![],
        offs: vec![],
        programs: vec![], owners: [None; 16],
        total_samples: 48_000,
    };
    let out = render_offline(score, 0.0, 24_000, &[100]);
    assert_eq!(onsets(&out, 1000), vec![12_345]);
}

#[test]
fn synth_pitch_within_five_cents() {
    for (pitch, sr) in [(40u8, 44_100u32), (45, 48_000), (64, 96_000), (76, 192_000)] {
        let hz = 440.0 * 2f64.powf((pitch as f64 - 69.0) / 12.0);
        let score = Score {
            sample_rate: sr,
            notes: vec![NoteEvent { at: 0, len: sr as u64, pitch, velocity: 0.8, track: 0, channel: 0, damp: 1.0 }],
            clicks: vec![],
            offs: vec![],
            programs: vec![], owners: [None; 16],
            total_samples: sr as u64,
        };
        let out = render_offline(score, 0.0, sr as usize / 2, &[512]);
        let x: Vec<f64> = out.chunks_exact(2).map(|f| f[0] as f64).skip(sr as usize / 10).take(sr as usize / 5).collect();
        // Autocorrelation peak near the expected period, refined by parabolic interpolation.
        let p0 = sr as f64 / hz;
        let ac = |lag: usize| x.iter().zip(&x[lag..]).map(|(a, b)| a * b).sum::<f64>();
        let (lo, hi) = ((p0 * 0.9) as usize, (p0 * 1.1) as usize);
        let best = (lo..=hi).max_by(|&a, &b| ac(a).partial_cmp(&ac(b)).unwrap()).unwrap();
        let (y0, y1, y2) = (ac(best - 1), ac(best), ac(best + 1));
        let period = best as f64 + 0.5 * (y0 - y2) / (y0 - 2.0 * y1 + y2);
        let cents = 1200.0 * (sr as f64 / period / hz).log2();
        assert!(cents.abs() < 5.0, "pitch {pitch} at {sr} Hz: {cents:.2} cents");
    }
}

#[test]
fn ties_extend_instead_of_retriggering() {
    let mut song = quarter_song(1, 120.0, 5);
    song.tracks[0].bars[0].voices[0].beats[1].notes[0].tie_destination = true;
    let map = tab_timing::TimeMap::new(&song);
    let s = Score::build(&song, &map, SR, None);
    assert_eq!(s.notes.len(), 3);
    assert_eq!(s.notes[0].len, 48_000); // two quarters at 120 bpm
    let _ = ClickEvent { at: 0, accent: true };
}


fn sf(name: &str) -> Option<std::path::PathBuf> {
    let p = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../assets/soundfonts").join(name);
    p.exists().then_some(p)
}

#[test]
fn soundfont_render_and_instrument_swap_never_allocate() {
    let Some(path) = sf("TimGM6mb.sf2") else { eprintln!("no SoundFont: skipped"); return };
    let song = quarter_song(8, 160.0, 7);
    let map = tab_timing::TimeMap::new(&song);
    let score = Box::new(Score::build(&song, &map, SR, None));
    let sf_inst = Box::new(audio_engine::Instrument::sound_font(&path, SR).unwrap());
    let pluck = Box::new(audio_engine::Instrument::pluck(SR));
    let (mut tx, rx) = RingBuffer::new(16);
    let (gtx, mut grx) = RingBuffer::new(4);
    let mut t = Transport::new(SR, rx, gtx, Arc::new(Shared::default()));
    tx.push(Command::Instrument(sf_inst)).ok().unwrap();
    tx.push(Command::Load(score)).ok().unwrap();
    tx.push(Command::Play).ok().unwrap();
    let mut buf = vec![0.0f32; 4096 * 2];
    let mut peak = 0.0f32;
    let mut pluck = Some(pluck);
    for k in 0..300 {
        if k == 150 {
            tx.push(Command::Instrument(pluck.take().unwrap())).ok().unwrap();
        }
        let n = [64, 512, 4096, 33][k % 4];
        assert_no_alloc(|| t.render(&mut buf[..n * 2]));
        peak = buf[..n * 2].iter().fold(peak, |m, x| m.max(x.abs()));
        while grx.pop().is_ok() {}
    }
    assert!(peak > 0.01, "SoundFont was silent");
}

#[test]
fn loop_wraps_back_to_its_start() {
    let song = quarter_song(4, 120.0, 0);
    let map = tab_timing::TimeMap::new(&song);
    let mut score = Score::build(&song, &map, SR, None);
    score.notes.clear();
    let (mut tx, rx) = RingBuffer::new(16);
    let (gtx, _grx) = RingBuffer::new(4);
    let shared = Arc::new(Shared::default());
    let mut t = Transport::new(SR, rx, gtx, shared.clone());
    tx.push(Command::Load(Box::new(score))).ok().unwrap();
    tx.push(Command::ClickGain(1.0)).ok().unwrap();
    // Loop bar 2 (2.0 s .. 4.0 s), start inside bar 1.
    tx.push(Command::Loop(Some((96_000, 192_000)))).ok().unwrap();
    tx.push(Command::Seek(72_000)).ok().unwrap();
    tx.push(Command::Play).ok().unwrap();
    let mut out = vec![0.0f32; 48_000 * 6 * 2];
    for chunk in out.chunks_mut(1000) {
        t.render(chunk);
    }
    // Clicks heard: 72k→96k: bar-1 beats at 72k; then loop 96k..192k repeatedly. Every onset maps into
    // the loop region after the first 0.5 s, and the position never passes its end.
    let pos = shared.position.load(std::sync::atomic::Ordering::Relaxed);
    assert!((96_000..=192_000).contains(&pos), "position {pos}");
    let on = onsets(&out, 1000);
    // 0.5 s in (24k frames) the first loop click (sample 96k of the score) sounds; the next pass starts 96k frames later.
    assert!(on.contains(&24_000) && on.contains(&(24_000 + 96_000)), "{on:?}");
}

/// A seek in the middle of a ringing note must not jump the signal (no click): the declicker
/// carries the last output smoothly to zero.
#[test]
fn seek_mid_note_does_not_click() {
    let song = quarter_song(4, 60.0, 0);
    let map = tab_timing::TimeMap::new(&song);
    let score = Box::new(Score::build(&song, &map, SR, None));
    let (mut tx, rx) = RingBuffer::new(16);
    let (gtx, _grx) = RingBuffer::new(4);
    let mut t = Transport::new(SR, rx, gtx, Arc::new(Shared::default()));
    tx.push(Command::Load(score)).ok().unwrap();
    tx.push(Command::Play).ok().unwrap();
    // 0.3 s into the first (one-second) note, where the string still rings loudly.
    let mut before = vec![0.0f32; (SR as usize * 3 / 10) * 2];
    t.render(&mut before);
    let last = before[before.len() - 2];
    assert!(last.abs() > 1e-3 || before.iter().any(|x| x.abs() > 0.01), "note should be sounding");
    // Jump far past the end of the song: only silence follows the cut.
    tx.push(Command::Seek(SR as u64 * 60)).ok().unwrap();
    let mut after = vec![0.0f32; 256 * 2];
    t.render(&mut after);
    let first = after[0];
    assert!((first - last).abs() <= last.abs() * 0.01 + 1e-6, "jump at the cut: {last} -> {first}");
    let tail = after[after.len() - 2].abs();
    assert!(tail < last.abs().max(1e-6), "the carried signal must decay");
}
