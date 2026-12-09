//! Live smoke test: plays a 3:4 polyrhythm for a few seconds on the default
//! output device and reports stream parameters and clock agreement.

use std::sync::Arc;
use std::time::{Duration, Instant};

use metronome_core::*;
use metronome_engine::Engine;

fn main() {
    let mut eng = Engine::start().expect("open default output");
    let sr = eng.sample_rate();
    println!("device sample rate: {sr} Hz");

    let mut s = Section::new(Tempo::Constant(120_000), Ratio::int(4));
    let mut a = Layer::new(3, Ratio::int(4));
    a.pan = -0.6;
    let mut b = Layer::new(4, Ratio::int(4));
    b.sound = SoundId(2);
    b.sub_sound = SoundId(2);
    b.pan = 0.6;
    s.layers.push(a);
    s.layers.push(b);
    let tl = Arc::new(Timeline::new(Program::new(vec![s], true), sr).unwrap());

    let p0 = eng.position();
    let t0 = Instant::now();
    eng.play(tl).unwrap();
    let mut clicks = 0;
    while t0.elapsed() < Duration::from_secs(5) {
        while eng.poll_click().is_some() {
            clicks += 1;
        }
        std::thread::sleep(Duration::from_millis(5));
    }
    let frames = eng.position() - p0;
    let wall = t0.elapsed().as_secs_f64();
    println!("clicks reported: {clicks} (expected ~{})", (5.0f64 * 2.0 * (3.0 + 4.0) / 4.0) as i32);
    println!("audio clock advanced {:.4} s for {:.4} s of wall time", frames as f64 / sr as f64, wall);
    println!("driver output latency estimate: {:.2} ms", eng.output_latency_ns() as f64 / 1e6);
    eng.stop().unwrap();
    std::thread::sleep(Duration::from_millis(100));
}
