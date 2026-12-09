//! Measures, on the real output device, how far the clicks drift from the
//! computer's clock. Silent (master gain 0): timing is identical.
//!
//!   cargo run --release -p metronome-engine --example syncheck -- <seconds> <a> <b> [--raw]
//!
//! `a` and `b` are the two layers' pulses per bar (b = 0 for a single layer).
//! `--raw` turns clock discipline off, i.e. the engine follows the device's
//! own sample clock as it did before.

use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use metronome_core::*;
use metronome_engine::Engine;
use metronome_engine::clock::Discipline;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let nums: Vec<u64> = args.iter().filter_map(|a| a.parse().ok()).collect();
    let secs = *nums.first().unwrap_or(&180);
    let (a, b) = (*nums.get(1).unwrap_or(&4) as u32, *nums.get(2).unwrap_or(&0) as u32);
    let raw = args.iter().any(|x| x == "--raw");

    let mut e = Engine::start().expect("audio output");
    let sr = e.sample_rate();
    e.set_master_gain(0.0).unwrap();
    let mut s = Section::new(Tempo::Constant(120_000), Ratio::int(4));
    s.layers.push(Layer::new(a, Ratio::int(4)));
    if b > 0 {
        s.layers.push(Layer::new(b, Ratio::int(4)));
    }
    let tl = Arc::new(Timeline::new(Program::new(vec![s], true), sr).unwrap());
    let mut pll = Discipline::new(sr);
    let mut feed = Instant::now();
    let shared = e.shared();

    // Let the clock estimate settle before the first click.
    let warm = Instant::now();
    while warm.elapsed() < Duration::from_secs(8) {
        std::thread::sleep(Duration::from_millis(250));
        let step = pll.observe(e.clock());
        if !raw {
            e.set_clock_step(step);
        }
    }
    e.play(tl).unwrap();

    let label = if b > 0 { format!("{a} against {b}") } else { format!("{a}/4") };
    println!("{} @ {sr} Hz | {label} at 120 BPM | {}", e.device_name(), if raw { "RAW device clock" } else { "disciplined" });
    let start = Instant::now();
    let wall0 = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs_f64();
    let mono0 = shared.epoch.elapsed().as_secs_f64();
    let mut first: Option<(f64, u64)> = None;
    let mut worst = [0.0f64; 2];
    let mut last = [0.0f64; 2];
    let mut count = 0u64;
    let mut next_report = 30;
    while start.elapsed() < Duration::from_secs(secs) {
        std::thread::sleep(Duration::from_millis(4));
        let r = e.clock();
        if feed.elapsed() >= Duration::from_millis(250) {
            feed = Instant::now();
            let step = pll.observe(r);
            if !raw {
                e.set_clock_step(step);
            }
        }
        while let Some(ev) = e.poll_click() {
            // Host time at which the timeline reaches this click.
            let t = r.host_ns as f64 / 1e9 + (ev.sample as f64 - r.pos) / sr as f64;
            let (t0, s0) = *first.get_or_insert((t, ev.sample));
            // Musical time since the first click, by exact arithmetic.
            let want = (ev.sample - s0) as f64 / sr as f64;
            let drift = ((t - t0) - want) * 1e3;
            let li = (ev.layer as usize).min(1);
            worst[li] = worst[li].max(drift.abs());
            last[li] = drift;
            count += 1;
        }
        if start.elapsed().as_secs() >= next_report {
            let st = pll.state();
            // The computer's two clocks against each other (NTP-steered vs raw).
            let wall = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs_f64() - wall0;
            let mono = shared.epoch.elapsed().as_secs_f64() - mono0;
            println!(
                "{:>4} s | clicks {:>5} | drift now: layer A {:+.3} ms{} | worst {:.3} ms | device {:+.1} ppm | system clock vs NTP {:+.2} ms",
                next_report,
                count,
                last[0],
                if b > 0 { format!(", layer B {:+.3} ms", last[1]) } else { String::new() },
                worst[0].max(worst[1]),
                st.device_ppm,
                (mono - wall) * 1e3
            );
            next_report += 30;
        }
    }
}
