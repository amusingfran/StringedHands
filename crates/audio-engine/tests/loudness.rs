//! Diagnostic: how loud the SoundFont render gets on real songs, and how fast it renders.
//! `cargo test -p audio-engine --release --test loudness -- --ignored --nocapture`
use std::path::PathBuf;
use std::time::Instant;

#[test]
#[ignore]
fn soundfont_levels_on_corpus() {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..");
    let sf = root.join("assets/soundfonts/GeneralUser-GS.sf2");
    let mut files: Vec<PathBuf> = std::fs::read_dir(root.join("corpus/gpx")).map(|rd| rd.flatten().map(|e| e.path()).collect()).unwrap_or_default();
    files.push(root.join("crates/gp-format/tests/ly/L5-01-prog-etude-7-8.ly"));
    files.sort();
    let sr = 48_000u32;
    for f in files.iter().filter(|p| p.extension().is_some_and(|x| x == "gpx" || x == "ly")) {
        let song = gp_format::open(f).unwrap();
        let map = tab_timing::TimeMap::new(&song);
        let score = audio_engine::Score::build(&song, &map, sr, None);
        let secs = (score.total_samples as f64 / sr as f64).min(60.0);
        let inst = audio_engine::Instrument::sound_font(&sf, sr).unwrap();
        let t0 = Instant::now();
        let out = audio_engine::render_offline_with(score, inst, 0.0, (secs * sr as f64) as usize, &[512]);
        let took = t0.elapsed().as_secs_f64();
        let peak = out.iter().fold(0.0f32, |m, x| m.max(x.abs()));
        let over = out.iter().filter(|x| x.abs() > 1.0).count();
        // Clicks: a jump between neighbouring samples far larger than the local slope.
        let l: Vec<f32> = out.iter().step_by(2).copied().collect();
        let mut jumps = 0; let mut worst = 0.0f32;
        for i in 2..l.len() {
            let d1 = (l[i] - l[i - 1]).abs(); let d0 = (l[i - 1] - l[i - 2]).abs();
            if d1 > 0.05 && d1 > 8.0 * d0.max(0.002) { jumps += 1; worst = worst.max(d1); }
        }
        println!("{:<44} peak {:>5.2} over1 {:>4} jumps {:>5} worst {:.3} speed x{:.0}", f.file_name().unwrap().to_string_lossy(), peak, over, jumps, worst, secs / took);
    }
}

#[cfg(debug_assertions)]
#[global_allocator]
static A: assert_no_alloc::AllocDisabler = assert_no_alloc::AllocDisabler;

/// Real songs through GeneralUser GS: the render callback must never allocate.
#[cfg(debug_assertions)]
#[test]
#[ignore]
fn soundfont_render_of_real_songs_never_allocates() {
    use std::sync::Arc;
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..");
    let sf = root.join("assets/soundfonts/GeneralUser-GS.sf2");
    let Ok(rd) = std::fs::read_dir(root.join("corpus/gpx")) else { return };
    let sr = 48_000u32;
    for f in rd.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x == "gpx")).take(8) {
        let song = gp_format::open(&f).unwrap();
        let map = tab_timing::TimeMap::new(&song);
        let score = Box::new(audio_engine::Score::build(&song, &map, sr, None));
        let inst = Box::new(audio_engine::Instrument::sound_font(&sf, sr).unwrap());
        let (mut tx, rx) = rtrb::RingBuffer::new(16);
        let (gtx, mut grx) = rtrb::RingBuffer::new(4);
        let mut t = audio_engine::Transport::new(sr, rx, gtx, Arc::new(audio_engine::Shared::default()));
        tx.push(audio_engine::Command::Instrument(inst)).ok().unwrap();
        tx.push(audio_engine::Command::Load(score)).ok().unwrap();
        tx.push(audio_engine::Command::Play).ok().unwrap();
        let mut buf = vec![0.0f32; 512 * 2];
        for _ in 0..(sr as usize * 20 / 512) {
            let mut allocs = 0;
            let r = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| assert_no_alloc::assert_no_alloc(|| t.render(&mut buf))));
            if r.is_err() { allocs += 1; }
            if allocs > 0 { panic!("{}: allocated in render", f.display()); }
            while grx.pop().is_ok() {}
        }
        println!("ok {}", f.file_name().unwrap().to_string_lossy());
    }
}
