//! Playback order and time map over the purchased corpus (skipped when absent).
use std::path::PathBuf;

#[test]
fn corpus_songs_have_sane_durations() {
    let dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../corpus/gpx");
    let Ok(rd) = std::fs::read_dir(&dir) else { eprintln!("no corpus: skipped"); return };
    let mut files: Vec<_> = rd.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x == "gpx")).collect();
    files.sort();
    for f in files {
        let song = gp_format::open(&f).unwrap();
        let t0 = std::time::Instant::now();
        let m = tab_timing::TimeMap::new(&song);
        let us = t0.elapsed().as_micros();
        let name = f.file_name().unwrap().to_string_lossy().to_string();
        assert!(m.bars.len() >= song.master_bars.len() / 2, "{name}: only {} of {} bars played", m.bars.len(), song.master_bars.len());
        assert!(m.bars.len() <= song.master_bars.len() * 8, "{name}: {} played bars", m.bars.len());
        assert!((30.0..1500.0).contains(&m.total_secs), "{name}: {:.0} s", m.total_secs);
        eprintln!("{name}: {} score bars → {} played, {}:{:02}, map {} µs", song.master_bars.len(), m.bars.len(), m.total_secs as u32 / 60, m.total_secs as u32 % 60, us);
    }
}
