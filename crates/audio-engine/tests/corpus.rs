//! Every corpus song renders at several device rates without NaN or clipping blow-ups (skipped when absent).
use std::path::PathBuf;

#[test]
fn corpus_renders_cleanly_at_common_rates() {
    let dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../corpus/gpx");
    let Ok(rd) = std::fs::read_dir(&dir) else { eprintln!("no corpus: skipped"); return };
    for f in rd.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x == "gpx")) {
        let song = gp_format::open(&f).unwrap();
        let map = tab_timing::TimeMap::new(&song);
        for sr in [44_100u32, 96_000] {
            let score = audio_engine::Score::build(&song, &map, sr, None);
            assert!(!score.notes.is_empty());
            let start = score.notes[0].at as usize;
            let mut s = score.clone();
            // Render 3 s from the first note.
            for n in &mut s.notes { n.at = n.at.saturating_sub(start as u64); }
            for c in &mut s.clicks { c.at = c.at.saturating_sub(start as u64); }
            let out = audio_engine::render_offline(s, 0.5, sr as usize * 3, &[512]);
            let peak = out.iter().fold(0.0f32, |m, x| m.max(x.abs()));
            assert!(out.iter().all(|x| x.is_finite()), "{}: NaN", f.display());
            assert!(peak > 0.01 && peak < 4.0, "{} at {sr}: peak {peak}", f.display());
        }
    }
}
