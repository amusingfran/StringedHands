//! What the tab sounds like. Built on the control thread, swapped into the transport whole.

use std::path::Path;
use std::sync::Arc;

use rustysynth::{SoundFont, Synthesizer, SynthesizerSettings};

use crate::synth::Synth;

/// Largest block rendered in one go; the transport splits larger ones.
pub const MAX_BLOCK: usize = 8192;

pub struct SoundFontSynth {
    synth: Synthesizer,
    left: Vec<f32>,
    right: Vec<f32>,
    pub gain: f32,
}

pub enum Instrument {
    /// Built-in plucked string ("Synthetic"): no files, tiny.
    Pluck(Synth),
    /// Any General MIDI SoundFont ("Realista", "Ligero" or one the user picks).
    SoundFont(Box<SoundFontSynth>),
}

impl Instrument {
    pub fn pluck(sample_rate: u32) -> Instrument {
        Instrument::Pluck(Synth::new(sample_rate))
    }

    /// Parse an .sf2 file (tens of ms for 30 MB). Never call on the audio thread.
    pub fn sound_font(path: &Path, sample_rate: u32) -> Result<Instrument, String> {
        let mut f = std::fs::File::open(path).map_err(|e| e.to_string())?;
        let sf = Arc::new(SoundFont::new(&mut f).map_err(|e| format!("{e:?}"))?);
        Self::from_sound_font(&sf, sample_rate)
    }

    /// Share one parsed SoundFont between instruments (e.g. after a sample-rate change).
    pub fn from_sound_font(sf: &Arc<SoundFont>, sample_rate: u32) -> Result<Instrument, String> {
        let mut settings = SynthesizerSettings::new(sample_rate as i32);
        settings.maximum_polyphony = 96;
        let synth = Synthesizer::new(sf, &settings).map_err(|e| format!("{e:?}"))?;
        Ok(Instrument::SoundFont(Box::new(SoundFontSynth { synth, left: vec![0.0; MAX_BLOCK], right: vec![0.0; MAX_BLOCK], gain: 1.0 })))
    }

    pub fn set_gain(&mut self, g: f32) {
        match self {
            Instrument::Pluck(s) => s.gain = g,
            Instrument::SoundFont(s) => s.gain = g,
        }
    }

    /// GM program per channel; sent on load and after every reset.
    pub fn programs(&mut self, programs: &[(u8, u8)]) {
        if let Instrument::SoundFont(s) = self {
            for &(ch, p) in programs {
                s.synth.process_midi_message(ch as i32, 0xC0, p as i32, 0);
            }
        }
    }

    /// MIDI control change (SoundFont only), e.g. 7 = channel volume.
    pub fn controller(&mut self, channel: u8, cc: u8, value: u8) {
        if let Instrument::SoundFont(s) = self {
            s.synth.process_midi_message(channel as i32, 0xB0, cc as i32, value.min(127) as i32);
        }
    }

    pub fn note_on(&mut self, channel: u8, pitch: u8, velocity: f32, len: u64, damp: f32, track: u8) {
        match self {
            // The plucked string has no drums: a drum hit as a pitched pluck would only confuse.
            Instrument::Pluck(_) if channel == crate::schedule::DRUMS => {}
            Instrument::Pluck(s) => s.note_on(pitch, velocity, len, damp, track),
            Instrument::SoundFont(s) => s.synth.note_on(channel as i32, pitch as i32, (velocity * 127.0).clamp(1.0, 127.0) as i32),
        }
    }

    pub fn note_off(&mut self, channel: u8, pitch: u8) {
        if let Instrument::SoundFont(s) = self {
            s.synth.note_off(channel as i32, pitch as i32);
        }
    }

    pub fn all_off(&mut self) {
        match self {
            Instrument::Pluck(s) => s.all_off(),
            Instrument::SoundFont(s) => s.synth.note_off_all(true),
        }
    }

    /// Add `out.len() / 2` stereo frames into `out` (at most `MAX_BLOCK`).
    pub fn render_add(&mut self, out: &mut [f32]) {
        match self {
            Instrument::Pluck(s) => s.render_add(out),
            Instrument::SoundFont(s) => {
                let n = (out.len() / 2).min(MAX_BLOCK);
                if n == 0 {
                    return;
                }
                let (l, r) = (&mut s.left[..n], &mut s.right[..n]);
                s.synth.render(l, r);
                for (i, f) in out.chunks_exact_mut(2).take(n).enumerate() {
                    f[0] += l[i] * s.gain;
                    f[1] += r[i] * s.gain;
                }
            }
        }
    }
}
