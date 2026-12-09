//! The five master exercises of METHOD.md §1.1 (fixtures written to the subset in §2.1): every one
//! must parse, keep each bar full, place notes on real strings and carry the effects it writes.

use gp_format::*;

fn load(name: &str) -> Song {
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/ly").join(name);
    let song = open(&path).unwrap_or_else(|e| panic!("{name}: {e}"));
    assert_eq!(song.tracks.len(), 1, "{name}: one guitar track");
    for (bi, (mb, bar)) in song.master_bars.iter().zip(&song.tracks[0].bars).enumerate() {
        let sum: u32 = bar.voices[0].beats.iter().filter(|b| !b.grace).map(|b| b.duration.ticks()).sum();
        assert_eq!(sum, mb.ticks(), "{name}: bar {} is not full", bi + 1);
        for n in bar.voices[0].beats.iter().flat_map(|b| &b.notes) {
            assert!((n.string as usize) < song.tracks[0].tuning.len() && n.fret <= 24, "{name}: bar {}: {n:?}", bi + 1);
        }
    }
    song
}

fn all_notes(s: &Song) -> Vec<&Note> {
    s.tracks[0].bars.iter().flat_map(|b| &b.voices[0].beats).flat_map(|b| &b.notes).collect()
}

#[test]
fn l1_isometric_anchor() {
    let s = load("L1-01-isometric-anchor.ly");
    assert_eq!(s.meta.title, "Isometric anchor");
    assert_eq!(s.master_bars.len(), 4);
    assert_eq!(s.master_bars[0].section.as_deref(), Some("A"));
    assert!(s.master_bars[2].repeat_start && s.master_bars[2].repeat_end == Some(2));
    assert_eq!(s.tempos[0].bpm, 70.0);
    assert!(all_notes(&s).iter().filter(|n| n.effects.hammer_origin).count() == 2);
}

#[test]
fn l2_mixed_escape_dorian() {
    let s = load("L2-01-mixed-escape-dorian.ly");
    assert_eq!(s.master_bars[0].key, 2);
    let n = all_notes(&s);
    assert!(n.iter().any(|n| n.effects.accent));
    assert_eq!(n.iter().filter(|n| n.effects.palm_mute).count(), 2);
    assert_eq!(n.iter().filter(|n| n.effects.dead).count(), 2);
    assert_eq!(s.tracks[0].bars[0].voices[0].beats[0].duration.tuplet, (6, 4));
}

#[test]
fn l3_session_pocket() {
    let s = load("L3-01-session-pocket-funk.ly");
    assert_eq!(s.master_bars.len(), 4, "R1*2 writes two empty bars");
    let b0 = &s.tracks[0].bars[0].voices[0].beats;
    assert!(b0[0].notes.iter().all(|n| n.effects.dead) && b0[0].notes.len() == 3);
    assert!(b0[1].notes.iter().all(|n| !n.effects.dead));
    let b1 = &s.tracks[0].bars[1].voices[0].beats;
    assert!(b1[0].grace && b1[2].grace);
    assert!(b1.iter().flat_map(|b| &b.notes).any(|n| n.tie_destination));
}

#[test]
fn l4_triad_pairs() {
    let s = load("L4-01-triad-pair-cascades.ly");
    assert_eq!(s.master_bars.len(), 6);
    assert_eq!(s.master_bars[0].key, 2);
    assert!(s.master_bars[2].repeat_start);
    assert_eq!((s.master_bars[3].alt_endings.clone(), s.master_bars[3].repeat_end), (vec![1], Some(2)));
    assert_eq!((s.master_bars[4].alt_endings.clone(), s.master_bars[4].repeat_end), (vec![2], None));
    let n = all_notes(&s);
    assert!(n.iter().any(|n| n.effects.slide == 1));
    assert!(n.iter().any(|n| n.effects.bend.is_some_and(|b| b.destination == 2.0)));
    assert!(n.iter().any(|n| n.effects.vibrato));
}

#[test]
fn l5_prog_etude_seven_strings() {
    let s = load("L5-01-prog-etude-7-8.ly");
    assert_eq!(s.tracks[0].tuning, vec![35, 40, 45, 50, 55, 59, 64]);
    let sigs: Vec<(u8, u8)> = s.master_bars.iter().map(|m| m.time_sig).collect();
    assert_eq!(sigs, vec![(7, 8), (7, 8), (5, 8), (9, 8)]);
    assert_eq!(s.master_bars[0].section.as_deref(), Some("A"));
    assert_eq!(s.master_bars[2].section.as_deref(), Some("B"));
    assert_eq!(s.tempos[0].bpm, 110.0);
    // Low B on the 7th string, open.
    assert_eq!((all_notes(&s)[0].string, all_notes(&s)[0].fret), (0, 0));
    assert!(all_notes(&s).iter().any(|n| n.effects.palm_mute));
}
