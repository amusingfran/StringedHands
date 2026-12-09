//! Built-in click sounds, synthesised once at startup (never on the audio
//! thread). Every sound starts with a non-zero first sample so onsets are
//! unambiguous in offline analysis.

use core::f32::consts::TAU;

pub struct SoundBank {
    pub sounds: Vec<Vec<f32>>,
}

pub const SOUND_NAMES: [&str; 6] = ["Click high", "Click low", "Wood", "Hat", "Beep", "Rim"];

/// Tiny deterministic noise source so renders are reproducible.
struct Lcg(u32);
impl Lcg {
    fn next(&mut self) -> f32 {
        self.0 = self.0.wrapping_mul(1664525).wrapping_add(1013904223);
        (self.0 >> 8) as f32 / (1 << 23) as f32 - 1.0
    }
}

fn shape(sr: f32, ms: f32, decay_ms: f32, mut synth: impl FnMut(f32, usize) -> f32) -> Vec<f32> {
    let n = (sr * ms / 1000.0) as usize;
    let attack = ((sr * 0.0004) as usize).max(2);
    let tau = decay_ms / 1000.0 * sr;
    let mut v: Vec<f32> = (0..n)
        .map(|i| {
            let t = (i as f32 + 0.5) / sr; // sample centre: never exactly 0 at the onset
            let env = (-(i as f32) / tau).exp();
            let atk = ((i + 1) as f32 / attack as f32).min(1.0);
            synth(t, i) * env * atk
        })
        .collect();
    // Fade the last 2 ms so nothing ends on a step.
    let f = ((sr * 0.002) as usize).min(n);
    for k in 0..f {
        v[n - 1 - k] *= k as f32 / f as f32;
    }
    let peak = v.iter().fold(0.0f32, |m, x| m.max(x.abs())).max(1e-6);
    v.iter_mut().for_each(|x| *x /= peak);
    v
}

impl SoundBank {
    pub fn new(sr: u32) -> SoundBank {
        let sr = sr as f32;
        let mut noise = Lcg(0x1234_5678);
        let mut sounds = Vec::new();
        // 0: high click
        sounds.push(shape(sr, 60.0, 9.0, |t, _| (TAU * 1760.0 * t).sin() + 0.4 * (TAU * 3520.0 * t).sin()));
        // 1: low click
        sounds.push(shape(sr, 60.0, 10.0, |t, _| (TAU * 1175.0 * t).sin() + 0.3 * (TAU * 2350.0 * t).sin()));
        // 2: wood block
        sounds.push(shape(sr, 120.0, 22.0, |t, _| {
            (TAU * 880.0 * t).sin() + 0.6 * (TAU * 1420.0 * t).sin() + 0.2 * (TAU * 2310.0 * t).sin()
        }));
        // 3: hat (differentiated noise = high-passed)
        let mut prev = 0.0;
        sounds.push(shape(sr, 70.0, 14.0, |_, _| {
            let x = noise.next();
            let y = x - prev;
            prev = x;
            y
        }));
        // 4: beep
        sounds.push(shape(sr, 90.0, 40.0, |t, _| (TAU * 1000.0 * t).sin()));
        // 5: rim
        sounds.push(shape(sr, 50.0, 6.0, |t, i| {
            (TAU * 2100.0 * t).sin() + 0.5 * (TAU * 3300.0 * t).sin() + 0.3 * if i < 40 { 1.0 } else { 0.0 }
        }));
        SoundBank { sounds }
    }

    pub fn get(&self, id: u8) -> &[f32] {
        &self.sounds[(id as usize).min(self.sounds.len() - 1)]
    }
}
