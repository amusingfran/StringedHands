//! The Polymeter metronome as a second, independent source on the Hub's one output stream
//! (decision 17). The song transport and the metronome never command each other: each has its
//! own queue, its own clock and its own gain; the callback only sums their output.
//!
//! The vendored `Mixer` overwrites the buffer it is given, so it renders into a scratch buffer
//! of its own and the result is added to the song's.

use std::sync::atomic::Ordering;
use std::sync::Arc;

use metronome_core::{Event, Sequencer, Timeline};
use metronome_engine::mixer::{ClockReading, Command as MCommand, Mixer, Report, Shared as MShared, ONE_FP};
use rtrb::{Consumer, Producer, RingBuffer};

use crate::instrument::MAX_BLOCK;
use crate::output::route;
use crate::transport::Transport;

/// Audio-thread half: song transport + metronome mixer + their scratch buffers.
pub struct Renderer {
    pub transport: Transport,
    pub mixer: Mixer,
    song: Vec<f32>,
    metro: Vec<f32>,
}

impl Renderer {
    pub fn new(transport: Transport, mixer: Mixer) -> Renderer {
        Renderer { transport, mixer, song: vec![0.0; MAX_BLOCK * 2], metro: vec![0.0; MAX_BLOCK * 2] }
    }

    /// Fill `data` (interleaved, `channels` wide) with both sources on the chosen pair.
    /// `host_ns` is the block's host time on the metronome's epoch. Allocation-free.
    pub fn render(&mut self, data: &mut [f32], channels: usize, first: usize, host_ns: u64) {
        for chunk in data.chunks_mut(MAX_BLOCK * channels) {
            let frames = chunk.len() / channels;
            let s = &mut self.song[..frames * 2];
            let m = &mut self.metro[..frames * 2];
            self.transport.render(s);
            self.mixer.render_at(m, host_ns);
            for (a, b) in s.iter_mut().zip(m.iter()) {
                *a = (*a + *b).clamp(-1.0, 1.0);
            }
            route(s, chunk, channels, first);
        }
    }
}

/// Control-thread half of the metronome.
pub struct MetroLink {
    commands: Producer<MCommand>,
    garbage: Consumer<Report>,
    clicks: Consumer<Event>,
    pub shared: Arc<MShared>,
    sample_rate: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MetroError {
    QueueFull,
    WrongRate,
}

/// Build both halves of a metronome at `sample_rate`.
pub fn metronome(sample_rate: u32, device_latency_frames: u32) -> (Mixer, MetroLink) {
    let (cmd_tx, cmd_rx) = RingBuffer::<MCommand>::new(256);
    let (garb_tx, garb_rx) = RingBuffer::<Report>::new(64);
    let (click_tx, click_rx) = RingBuffer::<Event>::new(4096);
    let shared = Arc::new(MShared::new());
    shared
        .device_latency_ns
        .store(device_latency_frames as u64 * 1_000_000_000 / sample_rate.max(1) as u64, Ordering::Relaxed);
    let mixer = Mixer::new(sample_rate, cmd_rx, garb_tx, click_tx, shared.clone());
    (mixer, MetroLink { commands: cmd_tx, garbage: garb_rx, clicks: click_rx, shared, sample_rate })
}

impl MetroLink {
    pub fn sample_rate(&self) -> u32 { self.sample_rate }

    fn send(&mut self, c: MCommand) -> Result<(), MetroError> {
        self.collect_garbage();
        self.commands.push(c).map_err(|_| MetroError::QueueFull)
    }

    /// Free objects the audio thread handed back.
    pub fn collect_garbage(&mut self) {
        while let Ok(Report::Garbage(b)) = self.garbage.pop() {
            drop(b);
        }
    }

    pub fn play(&mut self, tl: Arc<Timeline>) -> Result<(), MetroError> {
        if tl.sample_rate() != self.sample_rate {
            return Err(MetroError::WrongRate);
        }
        self.send(MCommand::Play(Box::new(Sequencer::new(tl, 0))))
    }

    /// Swap in an edited program keeping the beat phase.
    pub fn update(&mut self, tl: Arc<Timeline>) -> Result<(), MetroError> {
        if tl.sample_rate() != self.sample_rate {
            return Err(MetroError::WrongRate);
        }
        self.send(MCommand::Retarget(Box::new(Sequencer::new(tl, 0))))
    }

    pub fn stop(&mut self) -> Result<(), MetroError> { self.send(MCommand::Stop) }
    pub fn set_master_gain(&mut self, g: f32) -> Result<(), MetroError> { self.send(MCommand::MasterGain(g)) }
    pub fn set_layer_mute(&mut self, layer: u8, muted: bool) -> Result<(), MetroError> {
        self.send(MCommand::LayerMute { layer, muted })
    }
    pub fn set_layer_gain(&mut self, layer: u8, gain: f32) -> Result<(), MetroError> {
        self.send(MCommand::LayerGain { layer, gain })
    }

    pub fn poll_click(&mut self) -> Option<Event> { self.clicks.pop().ok() }

    /// True while a program is running (or was just sent and not yet rendered).
    pub fn playing(&self) -> bool { self.shared.playing.load(Ordering::Relaxed) }

    pub fn clock(&self) -> ClockReading { self.shared.clock() }

    /// Timeline samples per device frame (1.0 = follow the device clock).
    pub fn set_clock_step(&self, step: f64) {
        let fp = (step.clamp(0.99, 1.01) * ONE_FP as f64).round() as u64;
        self.shared.step_fp.store(fp, Ordering::Relaxed);
    }
}
