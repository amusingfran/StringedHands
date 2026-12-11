//! tabctl — inspect, print and play Guitar Pro files with Stringed Hands's engine.
//!
//!   tabctl info <file>
//!   tabctl dump <file> [--track N] [--bars A-B] [--width W]
//!   (play/render take --sound realista|ligero|sintetico)
//!   tabctl play <file> [--track N|all] [--click] [--from BAR] [--seconds S] [--device UID] [--pair N]
//!   tabctl render <file> <out.wav> [--track N|all] [--click] [--seconds S] [--rate HZ]
//!   tabctl devices

mod dump;

use std::path::Path;
use std::time::{Duration, Instant};

use audio_engine::output::{choose, OutputPrefs, OutputProvider, SystemProvider};
use audio_engine::{Command, Engine, Score};
use tab_timing::TimeMap;

fn arg(args: &[String], name: &str) -> Option<String> {
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
}

fn flag(args: &[String], name: &str) -> bool {
    args.iter().any(|a| a == name)
}

fn die(msg: impl std::fmt::Display) -> ! {
    eprintln!("tabctl: {msg}");
    std::process::exit(1)
}

fn usage() -> ! {
    die("usage: tabctl info|dump|play|render|devices <file> [options] (see source header)")
}

fn load(path: &str) -> gp_format::Song {
    gp_format::open(Path::new(path)).unwrap_or_else(|e| die(format!("{path}: {e}")))
}

/// `--track` is 1-based for humans; `all` or absent = all tracks.
fn tracks(args: &[String], song: &gp_format::Song) -> Option<Vec<usize>> {
    match arg(args, "--track").as_deref() {
        None | Some("all") => None,
        Some(t) => {
            let n: usize = t.parse().unwrap_or_else(|_| die("--track takes a number or 'all'"));
            if n == 0 || n > song.tracks.len() {
                die(format!("track {n} does not exist (1–{})", song.tracks.len()));
            }
            Some(vec![n - 1])
        }
    }
}

fn mmss(s: f64) -> String {
    format!("{}:{:04.1}", s as u64 / 60, s % 60.0)
}

fn info(song: &gp_format::Song, map: &TimeMap) {
    let m = &song.meta;
    println!("{} — {}{}", m.title, m.artist, if m.album.is_empty() { String::new() } else { format!(" ({})", m.album) });
    if !m.tabber.is_empty() { println!("{}", m.tabber); }
    println!("bars: {} in score, {} played · duration {} · tempo {:.0} bpm{}",
        song.master_bars.len(), map.bars.len(), mmss(map.total_secs), song.tempos[0].bpm,
        if song.tempos.len() > 1 { format!(" ({} changes)", song.tempos.len() - 1) } else { String::new() });
    let mut sigs: Vec<(u8, u8)> = song.master_bars.iter().map(|b| b.time_sig).collect();
    sigs.sort();
    sigs.dedup();
    println!("time signatures: {}", sigs.iter().map(|(n, d)| format!("{n}/{d}")).collect::<Vec<_>>().join(" "));
    for (i, t) in song.tracks.iter().enumerate() {
        let tuning: Vec<String> = t.tuning.iter().map(|&p| dump::pitch_name(p)).collect();
        let notes: usize = t.bars.iter().flat_map(|b| &b.voices).flat_map(|v| &v.beats).map(|b| b.notes.len()).sum();
        println!("  {}. {} — {} strings [{}]{} · {} notes", i + 1, t.name, t.tuning.len(), tuning.join(" "),
            if t.capo > 0 { format!(" capo {}", t.capo) } else { String::new() }, notes);
    }
    for w in &song.warnings { println!("  warning: {w}"); }
}

fn devices() {
    let list = SystemProvider.devices();
    if list.is_empty() { println!("no output devices"); }
    for d in list {
        println!("{} {} · {} ch · {} Hz · uid \"{}\"", if d.is_default { "*" } else { " " }, d.name, d.channels, d.sample_rate, d.uid);
    }
}

/// `--sound realista|ligero|sintetico` (default realista when its SoundFont is present).
fn instrument(args: &[String], sr: u32) -> audio_engine::Instrument {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../assets/soundfonts");
    let file = match arg(args, "--sound").as_deref() {
        Some("sintetico") => None,
        Some("ligero") => Some("TimGM6mb.sf2"),
        Some("realista") | None => Some("GeneralUser-GS.sf2"),
        Some(other) => die(format!("unknown sound '{other}' (realista, ligero, sintetico)")),
    };
    match file.map(|f| root.join(f)).filter(|p| p.exists()) {
        Some(p) => audio_engine::Instrument::sound_font(&p, sr).unwrap_or_else(|e| die(e)),
        None => audio_engine::Instrument::pluck(sr),
    }
}

fn build_score(song: &gp_format::Song, map: &TimeMap, sr: u32, args: &[String]) -> Score {
    let t = tracks(args, song);
    Score::build(song, map, sr, t.as_deref())
}

fn play(song: &gp_format::Song, map: &TimeMap, args: &[String]) {
    let prefs = OutputPrefs {
        pinned_uid: arg(args, "--device"),
        first_channel: arg(args, "--pair").and_then(|p| p.parse::<u16>().ok()).map_or(0, |p| p.saturating_sub(1) * 2),
    };
    let following = prefs.pinned_uid.is_none();
    let limit = arg(args, "--seconds").and_then(|s| s.parse::<f64>().ok());
    let from_bar = arg(args, "--from").and_then(|s| s.parse::<usize>().ok()).unwrap_or(1).max(1) - 1;
    let start_sec = map.bars.iter().find(|b| b.master >= from_bar).map_or(0.0, |b| b.start_sec);
    let click = flag(args, "--click");

    let open = |at_sec: f64| -> Engine {
        let choice = choose(&SystemProvider, &prefs).unwrap_or_else(|| die("no output device"));
        for n in &choice.notices { eprintln!("note: {n:?}"); }
        let mut e = Engine::open(choice).unwrap_or_else(|err| die(err));
        let sr = e.sample_rate();
        e.send(Command::Instrument(Box::new(instrument(args, sr)))).ok();
        e.send(Command::Load(Box::new(build_score(song, map, sr, args)))).ok();
        e.send(Command::ClickGain(if click { 0.6 } else { 0.0 })).ok();
        e.send(Command::Seek((at_sec * sr as f64) as u64)).ok();
        e.send(Command::Play).ok();
        e
    };
    let mut engine = open(start_sec);
    println!("playing on {} ({} Hz, {} ch, pair {}/{}) · latency {:.1} ms · Ctrl-C to stop",
        engine.choice.device.name, engine.sample_rate(), engine.choice.device.channels,
        engine.choice.first_channel + 1, engine.choice.first_channel + 2, engine.latency_secs() * 1e3);
    let t0 = Instant::now();
    let mut last_check = Instant::now();
    loop {
        std::thread::sleep(Duration::from_millis(100));
        // What is heard now is what was rendered `latency` ago.
        let heard = (engine.position_secs() - engine.latency_secs()).max(0.0);
        let (pi, tick) = map.locate(heard);
        let pb = map.bars[pi.min(map.bars.len() - 1)];
        let beat = tick / (gp_format::TPQ * 4 / song.master_bars[pb.master].time_sig.1.max(1) as u32) + 1;
        print!("\r  {}  bar {:>3}  beat {}   ", mmss(heard), pb.master + 1, beat);
        use std::io::Write;
        std::io::stdout().flush().ok();
        if engine.shared.finished.load(std::sync::atomic::Ordering::Relaxed) || limit.is_some_and(|l| t0.elapsed().as_secs_f64() >= l) {
            break;
        }
        if last_check.elapsed() > Duration::from_millis(500) {
            last_check = Instant::now();
            if let Some(why) = engine.stale(following) {
                // Reopen and continue from the same musical position (sample rates may differ).
                eprintln!("\nreopening output ({why:?}) at {}", mmss(heard));
                drop(engine);
                engine = open(heard);
            }
        }
    }
    println!();
}

fn write_wav(path: &str, sr: u32, stereo: &[f32]) -> std::io::Result<()> {
    let data: Vec<u8> = stereo.iter().flat_map(|x| ((x.clamp(-1.0, 1.0) * 32767.0) as i16).to_le_bytes()).collect();
    let mut h = Vec::with_capacity(44 + data.len());
    h.extend_from_slice(b"RIFF");
    h.extend_from_slice(&(36 + data.len() as u32).to_le_bytes());
    h.extend_from_slice(b"WAVEfmt ");
    h.extend_from_slice(&16u32.to_le_bytes());
    h.extend_from_slice(&1u16.to_le_bytes());
    h.extend_from_slice(&2u16.to_le_bytes());
    h.extend_from_slice(&sr.to_le_bytes());
    h.extend_from_slice(&(sr * 4).to_le_bytes());
    h.extend_from_slice(&4u16.to_le_bytes());
    h.extend_from_slice(&16u16.to_le_bytes());
    h.extend_from_slice(b"data");
    h.extend_from_slice(&(data.len() as u32).to_le_bytes());
    h.extend_from_slice(&data);
    std::fs::write(path, h)
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some(cmd) = args.first().map(String::as_str) else { usage() };
    if cmd == "devices" {
        return devices();
    }
    let Some(file) = args.get(1) else { usage() };
    let t0 = Instant::now();
    let song = load(file);
    let map = TimeMap::new(&song);
    let parse_ms = t0.elapsed().as_secs_f64() * 1e3;
    match cmd {
        "info" => {
            info(&song, &map);
            println!("(parsed in {parse_ms:.1} ms)");
        }
        "dump" => {
            let track = tracks(&args, &song).map_or(0, |t| t[0]);
            let (from, to) = arg(&args, "--bars")
                .and_then(|r| r.split_once('-').and_then(|(a, b)| Some((a.parse::<usize>().ok()?, b.parse::<usize>().ok()?))))
                .map_or((0, song.master_bars.len()), |(a, b)| (a.max(1) - 1, b));
            let width = arg(&args, "--width").and_then(|w| w.parse().ok()).unwrap_or(120);
            println!("{} — track {}: {}\n", song.meta.title, track + 1, song.tracks[track].name);
            print!("{}", dump::dump(&song, track, from, to, width));
        }
        "play" => play(&song, &map, &args),
        "render" => {
            let out = args.get(2).filter(|a| !a.starts_with("--")).unwrap_or_else(|| usage());
            let sr: u32 = arg(&args, "--rate").and_then(|r| r.parse().ok()).unwrap_or(48_000);
            let secs = arg(&args, "--seconds").and_then(|s| s.parse::<f64>().ok()).unwrap_or(map.total_secs + 1.0);
            let score = build_score(&song, &map, sr, &args);
            let audio = audio_engine::render_offline_with(score, instrument(&args, sr), if flag(&args, "--click") { 0.6 } else { 0.0 }, (secs * sr as f64) as usize, &[512]);
            write_wav(out, sr, &audio).unwrap_or_else(|e| die(e));
            println!("wrote {out}: {} at {sr} Hz", mmss(secs));
        }
        _ => usage(),
    }
}
