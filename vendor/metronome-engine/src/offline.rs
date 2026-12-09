//! Deterministic offline rendering through the exact same `Mixer` used for
//! live playback. Used by tests and for exporting audio.

use std::sync::Arc;

use metronome_core::{Sequencer, Timeline};
use rtrb::RingBuffer;

use crate::mixer::{Command, Mixer, Shared};

/// Render `frames` stereo frames (interleaved) of `tl`, calling the mixer
/// with the given block sizes in rotation (to exercise block boundaries).
pub fn render_offline(tl: &Arc<Timeline>, frames: usize, block_sizes: &[usize]) -> Vec<f32> {
    let (mut cmd_tx, cmd_rx) = RingBuffer::<Command>::new(64);
    let (garb_tx, _garb_rx) = RingBuffer::new(64);
    let (click_tx, mut click_rx) = RingBuffer::new(1 << 16);
    let mut mixer = Mixer::new(tl.sample_rate(), cmd_rx, garb_tx, click_tx, std::sync::Arc::new(Shared::new()));
    cmd_tx.push(Command::Play(Box::new(Sequencer::new(tl.clone(), 0)))).ok().unwrap();

    let mut out = vec![0.0f32; frames * 2];
    let mut done = 0;
    let mut i = 0;
    while done < frames {
        let n = block_sizes[i % block_sizes.len()].min(frames - done);
        mixer.render(&mut out[done * 2..(done + n) * 2]);
        done += n;
        i += 1;
        while click_rx.pop().is_ok() {}
    }
    out
}
