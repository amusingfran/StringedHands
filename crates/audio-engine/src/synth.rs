//! Plucked-string synth (Karplus–Strong with fractional delay). Built-in so the Hub sounds with no
//! SoundFont; rustysynth takes over when the user picks an .sf2. Allocation-free after `new`.

pub const MAX_VOICES: usize = 48;
/// Lowest playable pitch (MIDI 21 = A0, 27.5 Hz) sets the delay-line capacity.
const MIN_HZ: f32 = 27.0;

struct Voice {
    buf: Vec<f32>,
    len: f32,
    write: usize,
    gain: f32,
    loss: f32,
    remaining: u64,
    release: bool,
    age: u64,
    active: bool,
    last: f32,
    pitch: u8,
    track: u8,
}

pub struct Synth {
    pub gain: f32,
    voices: Vec<Voice>,
    sample_rate: f32,
    noise: u32,
    clock: u64,
}

fn hz(pitch: u8) -> f32 {
    440.0 * 2f32.powf((pitch as f32 - 69.0) / 12.0)
}

impl Synth {
    pub fn new(sample_rate: u32) -> Synth {
        let cap = (sample_rate as f32 / MIN_HZ) as usize + 4;
        let voices = (0..MAX_VOICES)
            .map(|_| Voice { buf: vec![0.0; cap], len: 0.0, write: 0, gain: 0.0, loss: 0.996, remaining: 0, release: false, age: 0, active: false, last: 0.0, pitch: 0, track: 0 })
            .collect();
        Synth { gain: 1.0, voices, sample_rate: sample_rate as f32, noise: 0x9E37_79B9, clock: 0 }
    }

    fn rand(&mut self) -> f32 {
        self.noise ^= self.noise << 13;
        self.noise ^= self.noise >> 17;
        self.noise ^= self.noise << 5;
        (self.noise as f32 / u32::MAX as f32) * 2.0 - 1.0
    }

    pub fn note_on(&mut self, pitch: u8, velocity: f32, len: u64, damp: f32, track: u8) {
        self.clock += 1;
        // A new note on the same pitch of the same track ends the old one (like a guitar string), but
        // with its short release in a voice of its own: restarting the voice in place would jump the
        // signal and click. Only with every voice busy is the oldest taken over.
        for v in self.voices.iter_mut().filter(|v| v.active && v.track == track && v.pitch == pitch) {
            v.remaining = 0;
            v.release = true;
        }
        let slot = self
            .voices
            .iter()
            .position(|v| !v.active)
            .unwrap_or_else(|| self.voices.iter().enumerate().min_by_key(|(_, v)| v.age).map(|(i, _)| i).unwrap());
        let f = hz(pitch).max(MIN_HZ);
        // The two-point average adds half a sample of delay.
        let len_f = (self.sample_rate / f - 0.5).min(self.voices[slot].buf.len() as f32 - 2.0);
        let n = len_f.ceil() as usize + 1;
        // Brighter attack for higher velocity: blend noise with its own lowpass.
        let mut lp = 0.0;
        let bright = 0.35 + 0.65 * velocity;
        for i in 0..n {
            let r = self.rand();
            lp += 0.5 * (r - lp);
            self.voices[slot].buf[i] = bright * r + (1.0 - bright) * lp;
        }
        // Per-sample loss so a note decays −60 dB in about `t60` seconds, shorter for high notes and mutes.
        let t60 = (2.5 * damp * (110.0 / f).powf(0.35)).max(0.02);
        let loss = 10f32.powf(-3.0 / (t60 * f));
        let clock = self.clock;
        let v = &mut self.voices[slot];
        v.len = len_f;
        v.write = n;
        v.gain = 0.25 * velocity;
        v.loss = loss;
        v.remaining = len;
        v.release = false;
        v.age = clock;
        v.active = true;
        v.last = 0.0;
        v.pitch = pitch;
        v.track = track;
    }

    pub fn all_off(&mut self) {
        for v in &mut self.voices {
            v.active = false;
        }
    }

    /// Add `frames` mono samples into `out[i * stride]`-style stereo interleaved output (both channels).
    pub fn render_add(&mut self, out: &mut [f32]) {
        let sr = self.sample_rate;
        let master = self.gain;
        for v in self.voices.iter_mut().filter(|v| v.active) {
            let cap = v.buf.len();
            for frame in out.chunks_exact_mut(2) {
                // Fractional read `len` samples behind the write head.
                let pos = v.write as f32 - v.len;
                let pos = if pos < 0.0 { pos + cap as f32 } else { pos };
                let i0 = pos as usize % cap;
                let i1 = (i0 + 1) % cap;
                let fr = pos - pos.floor();
                let x = v.buf[i0] * (1.0 - fr) + v.buf[i1] * fr;
                let y = 0.5 * (x + v.last) * v.loss;
                v.last = x;
                v.buf[v.write % cap] = y;
                v.write = (v.write + 1) % cap;
                let s = y * v.gain * master;
                frame[0] += s;
                frame[1] += s;
                if v.remaining > 0 {
                    v.remaining -= 1;
                } else if !v.release {
                    v.release = true;
                }
                if v.release {
                    // ~30 ms release after note-off.
                    v.gain *= 1.0 - 1.0 / (0.03 * sr);
                    if v.gain < 1e-4 {
                        v.active = false;
                        break;
                    }
                }
            }
        }
    }
}
