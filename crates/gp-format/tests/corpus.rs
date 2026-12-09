//! Opens every file in `corpus/` and checks invariants. Skips (with a note) when the corpus is absent:
//! it is purchased material and is not in git.

use std::path::PathBuf;

pub fn corpus_files() -> Vec<PathBuf> {
    let dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../corpus");
    let mut out = Vec::new();
    let mut stack = vec![dir];
    while let Some(d) = stack.pop() {
        let Ok(rd) = std::fs::read_dir(&d) else { continue };
        for e in rd.flatten() {
            let p = e.path();
            if p.is_dir() {
                stack.push(p);
            } else if matches!(p.extension().and_then(|x| x.to_str()), Some("gpx" | "gp")) {
                out.push(p);
            }
        }
    }
    out.sort();
    out
}

#[test]
fn every_corpus_file_parses_and_holds_invariants() {
    let files = corpus_files();
    if files.is_empty() {
        eprintln!("corpus/ is empty: skipped");
        return;
    }
    let mut bad_bars = 0usize;
    let mut total_bars = 0usize;
    for f in &files {
        let t0 = std::time::Instant::now();
        let song = gp_format::open(f).unwrap_or_else(|e| panic!("{}: {e}", f.display()));
        let ms = t0.elapsed().as_secs_f64() * 1e3;
        let name = f.file_name().unwrap().to_string_lossy();
        assert!(!song.tracks.is_empty(), "{name}: no tracks");
        assert!(!song.master_bars.is_empty(), "{name}: no bars");
        assert!(song.tempos[0].bpm > 10.0 && song.tempos[0].bpm < 500.0, "{name}: tempo {}", song.tempos[0].bpm);
        for t in &song.tracks {
            assert_eq!(t.bars.len(), song.master_bars.len(), "{name}: bar count");
            assert!((4..=9).contains(&t.tuning.len()), "{name}: {} strings", t.tuning.len());
            for (bi, (bar, mb)) in t.bars.iter().zip(&song.master_bars).enumerate() {
                for v in &bar.voices {
                    for b in &v.beats {
                        for n in &b.notes {
                            assert!(n.fret <= 30, "{name} bar {}: fret {}", bi + 1, n.fret);
                            assert!((n.string as usize) < t.tuning.len(), "{name} bar {}: string {}", bi + 1, n.string);
                        }
                    }
                    let sum: u32 = v.beats.iter().filter(|b| !b.grace).map(|b| b.duration.ticks()).sum();
                    total_bars += 1;
                    // GP allows incomplete (pickup, empty) and occasionally overfull bars; count, don't fail.
                    if sum != mb.ticks() && sum != 0 {
                        bad_bars += 1;
                    }
                }
            }
        }
        eprintln!("{name}: {} tracks, {} bars, {:.0} bpm, {} warnings, {:.1} ms", song.tracks.len(), song.master_bars.len(), song.tempos[0].bpm, song.warnings.len(), ms);
    }
    eprintln!("{} files; voices whose length differs from the time signature: {bad_bars}/{total_bars}", files.len());
    assert!(bad_bars * 100 < total_bars, "too many bars with a wrong length: {bad_bars}/{total_bars}");
}
