//! Every track plays with its own instrument: drums on the GM drum channel, one channel per pitched
//! track while they last, and a volume per track.

use audio_engine::schedule::{assign_channels, Score, DRUMS, MUTED_GUITAR};
use gp_format::{Bar, Beat, DrumHead, Duration, MasterBar, Note, NoteEffects, NoteValue, Song, TempoChange, Track, Voice};
use tab_timing::TimeMap;

const SR: u32 = 48_000;

fn beat(notes: Vec<Note>) -> Beat {
    Beat { duration: Duration { value: NoteValue::Quarter, dots: 0, tuplet: (1, 1) }, notes, grace: false }
}

fn track(name: &str, program: u8, percussion: bool, note: Note) -> Track {
    Track {
        name: name.into(),
        tuning: if percussion { vec![] } else { vec![40, 45, 50, 55, 59, 64] },
        program,
        percussion,
        bars: vec![Bar { voices: vec![Voice { beats: vec![beat(vec![note.clone()]); 4] }] }],
        ..Default::default()
    }
}

fn song(tracks: Vec<Track>) -> Song {
    Song {
        master_bars: vec![MasterBar { time_sig: (4, 4), ..Default::default() }],
        tempos: vec![TempoChange { bar: 0, position: 0.0, bpm: 120.0, linear: false }],
        tracks,
        ..Default::default()
    }
}

fn kick() -> Note { Note { midi: Some(36), drum: Some(DrumHead { staff_line: 8, cross: false }), ..Default::default() } }
fn fret(f: u8) -> Note { Note { string: 0, fret: f, ..Default::default() } }

#[test]
fn drums_play_on_the_drum_channel_and_others_keep_their_program() {
    let s = song(vec![
        track("Drums", 0, true, kick()),
        track("Bass", 33, false, fret(3)),
        track("Piano", 0, false, Note { midi: Some(60), ..fret(0) }),
    ]);
    let score = Score::build(&s, &TimeMap::new(&s), SR, None);
    let drums: Vec<_> = score.notes.iter().filter(|n| n.track == 0).collect();
    assert_eq!(drums.len(), 4);
    assert!(drums.iter().all(|n| n.channel == DRUMS && n.pitch == 36));
    // The stated MIDI pitch wins over string + fret.
    assert!(score.notes.iter().filter(|n| n.track == 2).all(|n| n.pitch == 60));
    let bass = score.notes.iter().find(|n| n.track == 1).unwrap().channel;
    let piano = score.notes.iter().find(|n| n.track == 2).unwrap().channel;
    assert_ne!(bass, piano);
    assert!(score.programs.contains(&(bass, 33)));
    assert!(score.programs.contains(&(piano, 0)));
    assert!(!score.programs.iter().any(|&(c, _)| c == DRUMS), "the drum channel keeps its drum kit");
    assert_eq!(score.owners[DRUMS as usize], Some(0));
}

#[test]
fn thirteen_instruments_do_not_overwrite_each_other() {
    let mut tracks: Vec<Track> = (0..12).map(|i| track(&format!("T{i}"), 40 + i as u8, false, fret(i as u8))).collect();
    tracks.insert(0, track("Drums", 0, true, kick()));
    let s = song(tracks);
    let ch = assign_channels(&s);
    assert_eq!(ch[0], (DRUMS, DRUMS));
    let mut pitched: Vec<u8> = ch[1..].iter().map(|c| c.0).collect();
    pitched.sort();
    pitched.dedup();
    assert_eq!(pitched.len(), 12, "each pitched track has a channel of its own");
    assert!(!pitched.contains(&DRUMS));
}

#[test]
fn only_palm_muting_guitars_get_a_muted_twin() {
    let pm = Note { effects: NoteEffects { palm_mute: true, ..Default::default() }, ..fret(5) };
    let s = song(vec![track("Gtr", 29, false, pm.clone()), track("Sax", 64, false, pm), track("Clean", 27, false, fret(5))]);
    let ch = assign_channels(&s);
    assert_ne!(ch[0].0, ch[0].1);
    assert_eq!(ch[1].0, ch[1].1, "a sax has no palm mute sound");
    assert_eq!(ch[2].0, ch[2].1);
    let score = Score::build(&s, &TimeMap::new(&s), SR, None);
    assert!(score.programs.contains(&(ch[0].1, MUTED_GUITAR)));
}

#[test]
fn track_volume_scales_what_the_track_plays() {
    use audio_engine::transport::{Command, Shared, Transport};
    use audio_engine::Instrument;
    use rtrb::RingBuffer;
    use std::sync::Arc;
    let rms = |gain: f32| {
        let s = song(vec![track("Gtr", 25, false, fret(5))]);
        let score = Score::build(&s, &TimeMap::new(&s), SR, None);
        let (mut tx, rx) = RingBuffer::new(16);
        let (gtx, _g) = RingBuffer::new(4);
        let mut t = Transport::new(SR, rx, gtx, Arc::new(Shared::default()));
        let _ = tx.push(Command::Instrument(Box::new(Instrument::pluck(SR))));
        let _ = tx.push(Command::Load(Box::new(score)));
        let _ = tx.push(Command::Volume { track: 0, gain });
        let _ = tx.push(Command::Play);
        let mut out = vec![0.0f32; SR as usize * 2];
        for c in out.chunks_mut(1024) {
            t.render(c);
        }
        (out.iter().map(|x| x * x).sum::<f32>() / out.len() as f32).sqrt()
    };
    let (full, quarter, silent) = (rms(1.0), rms(0.25), rms(0.0));
    assert!(full > 0.001);
    assert!((quarter / full - 0.25).abs() < 0.05, "{quarter} vs {full}");
    assert_eq!(silent, 0.0);
}
