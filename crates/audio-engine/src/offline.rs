//! Deterministic offline render through the same `Transport` used live. For tests and export.

use std::sync::Arc;

use rtrb::RingBuffer;

use crate::instrument::Instrument;
use crate::schedule::Score;
use crate::transport::{Command, Shared, Transport};

/// Render `frames` stereo frames of `score`, calling the transport with `block_sizes` in rotation.
pub fn render_offline(score: Score, click_gain: f32, frames: usize, block_sizes: &[usize]) -> Vec<f32> {
    let sr = score.sample_rate;
    render_offline_with(score, Instrument::pluck(sr), click_gain, frames, block_sizes)
}

/// As `render_offline`, with a given instrument (e.g. a SoundFont).
pub fn render_offline_with(score: Score, instrument: Instrument, click_gain: f32, frames: usize, block_sizes: &[usize]) -> Vec<f32> {
    let sr = score.sample_rate;
    let (mut tx, rx) = RingBuffer::new(16);
    let (gtx, _grx) = RingBuffer::new(4);
    let mut t = Transport::new(sr, rx, gtx, Arc::new(Shared::default()));
    let _ = tx.push(Command::Instrument(Box::new(instrument)));
    let _ = tx.push(Command::Load(Box::new(score)));
    let _ = tx.push(Command::ClickGain(click_gain));
    let _ = tx.push(Command::Play);
    let mut out = vec![0.0f32; frames * 2];
    let (mut done, mut i) = (0, 0);
    while done < frames {
        let n = block_sizes[i % block_sizes.len()].max(1).min(frames - done);
        t.render(&mut out[done * 2..(done + n) * 2]);
        done += n;
        i += 1;
    }
    out
}
