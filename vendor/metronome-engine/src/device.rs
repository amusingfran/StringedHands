//! CoreAudio output via cpal, and the control-thread handle.

use std::fmt;
use std::sync::Arc;
use std::sync::atomic::Ordering;

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use metronome_core::{Event, ProgramError, Sequencer, Timeline};
use rtrb::{Consumer, Producer, RingBuffer};

use crate::mixer::{Command, Mixer, Report, Shared};
use crate::probe::{self, OutputInfo};

#[derive(Debug)]
pub enum EngineError {
    NoDevice,
    Config(String),
    Stream(String),
    Program(ProgramError),
    QueueFull,
}

impl fmt::Display for EngineError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{self:?}")
    }
}
impl std::error::Error for EngineError {}

pub struct Engine {
    _stream: cpal::Stream,
    sample_rate: u32,
    commands: Producer<Command>,
    garbage: Consumer<Report>,
    clicks: Consumer<Event>,
    shared: Arc<Shared>,
    /// The default output as it was when the stream was opened.
    opened_on: OutputInfo,
    device_name: String,
}

/// Why the stream should be reopened, if at all.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stale {
    /// The driver reported an error (device unplugged, etc.).
    StreamError,
    /// The system's default output is now a different device.
    DeviceChanged,
    /// The device now runs at a different sample rate than the stream.
    RateChanged,
}

impl Engine {
    /// Open the default output device. Sample rate is whatever the device
    /// runs at, so no resampling is ever involved.
    pub fn start() -> Result<Engine, EngineError> {
        let host = cpal::default_host();
        let device = host.default_output_device().ok_or(EngineError::NoDevice)?;
        let opened_on = probe::default_output();
        let device_name = device.name().unwrap_or_else(|_| "Unknown output".into());
        let supported = device
            .default_output_config()
            .map_err(|e| EngineError::Config(e.to_string()))?;
        let sample_rate = supported.sample_rate().0;
        let channels = supported.channels() as usize;
        if supported.sample_format() != cpal::SampleFormat::F32 {
            return Err(EngineError::Config(format!("unsupported format {:?}", supported.sample_format())));
        }
        let config: cpal::StreamConfig = supported.into();

        let (cmd_tx, cmd_rx) = RingBuffer::<Command>::new(256);
        let (garb_tx, garb_rx) = RingBuffer::<Report>::new(64);
        let (click_tx, click_rx) = RingBuffer::<Event>::new(4096);
        let shared = Arc::new(Shared::new());

        let mut mixer = Mixer::new(sample_rate, cmd_rx, garb_tx, click_tx, shared.clone());
        let lat_w = shared.clone();
        let err_w = shared.clone();
        if sample_rate > 0 {
            shared.device_latency_ns.store(
                opened_on.latency_frames as u64 * 1_000_000_000 / sample_rate as u64,
                Ordering::Relaxed,
            );
        }
        // Scratch for non-stereo devices, allocated here, not in the callback.
        let mut scratch = vec![0.0f32; 16384 * 2];
        // Host time of each block comes from the driver's own timestamps
        // (smooth, unlike the moment the callback happens to run). They are
        // re-based on the first callback so they share `Shared::epoch`.
        let mut base: Option<(cpal::StreamInstant, u64)> = None;

        let stream = device
            .build_output_stream(
                &config,
                move |data: &mut [f32], info: &cpal::OutputCallbackInfo| {
                    let frames = data.len() / channels;
                    let ts = info.timestamp();
                    let now = lat_w.epoch.elapsed().as_nanos() as u64;
                    let (first, first_ns) = *base.get_or_insert((ts.callback, now));
                    let host = match ts.callback.duration_since(&first) {
                        Some(d) => first_ns + d.as_nanos() as u64,
                        None => now,
                    };
                    if channels == 2 {
                        mixer.render_at(data, host);
                    } else if frames * 2 <= scratch.len() {
                        mixer.render_at(&mut scratch[..frames * 2], host);
                        for (f, chunk) in data.chunks_exact_mut(channels).enumerate() {
                            chunk.fill(0.0);
                            chunk[0] = scratch[2 * f];
                            if channels > 1 {
                                chunk[1] = scratch[2 * f + 1];
                            }
                        }
                    } else {
                        data.fill(0.0);
                    }
                    if let Some(d) = ts.playback.duration_since(&ts.callback) {
                        lat_w.latency_ns.store(d.as_nanos() as u64, Ordering::Relaxed);
                    }
                },
                move |e| {
                    eprintln!("audio stream error: {e}");
                    err_w.stream_error.store(true, Ordering::Relaxed);
                },
                None,
            )
            .map_err(|e| EngineError::Stream(e.to_string()))?;
        stream.play().map_err(|e| EngineError::Stream(e.to_string()))?;

        Ok(Engine {
            _stream: stream,
            sample_rate,
            commands: cmd_tx,
            garbage: garb_rx,
            clicks: click_rx,
            shared,
            opened_on,
            device_name,
        })
    }

    pub fn device_name(&self) -> &str {
        &self.device_name
    }

    /// The default output as it was when this stream was opened.
    pub fn opened_on(&self) -> OutputInfo {
        self.opened_on
    }

    /// Does the stream still match the system's audio setup? `None` = fine.
    /// Cheap (a few HAL property reads); call it from the control thread.
    pub fn stale(&self) -> Option<Stale> {
        if self.shared.stream_error.load(Ordering::Relaxed) {
            return Some(Stale::StreamError);
        }
        let now = probe::default_output();
        if now.device_id == 0 || self.opened_on.device_id == 0 {
            return None;
        }
        if now.device_id != self.opened_on.device_id {
            return Some(Stale::DeviceChanged);
        }
        if now.nominal_rate > 0.0 && (now.nominal_rate - self.sample_rate as f64).abs() > 0.5 {
            return Some(Stale::RateChanged);
        }
        None
    }

    /// A consistent reading of the audio clock against the host clock.
    pub fn clock(&self) -> crate::mixer::ClockReading {
        self.shared.clock()
    }

    /// Timeline samples advanced per device frame (1.0 = follow the device).
    pub fn set_clock_step(&self, step: f64) {
        let fp = (step.clamp(0.99, 1.01) * crate::mixer::ONE_FP as f64).round() as u64;
        self.shared.step_fp.store(fp, Ordering::Relaxed);
    }

    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }

    /// Frames rendered so far (audio-thread clock).
    pub fn position(&self) -> u64 {
        self.shared.position.load(Ordering::Relaxed)
    }

    /// Lock-free transport state for UI animation.
    pub fn shared(&self) -> Arc<Shared> {
        self.shared.clone()
    }

    /// Delay from rendering a frame to hearing it: the I/O buffer plus the
    /// device's own latency.
    pub fn output_latency_ns(&self) -> u64 {
        self.shared.latency_ns.load(Ordering::Relaxed) + self.shared.device_latency_ns.load(Ordering::Relaxed)
    }

    fn send(&mut self, c: Command) -> Result<(), EngineError> {
        self.collect_garbage();
        self.commands.push(c).map_err(|_| EngineError::QueueFull)
    }

    /// Free objects the audio thread handed back.
    pub fn collect_garbage(&mut self) {
        while let Ok(Report::Garbage(b)) = self.garbage.pop() {
            drop(b);
        }
    }

    pub fn play(&mut self, tl: Arc<Timeline>) -> Result<(), EngineError> {
        if tl.sample_rate() != self.sample_rate {
            return Err(EngineError::Program(ProgramError::SampleRate));
        }
        self.send(Command::Play(Box::new(Sequencer::new(tl, 0))))
    }

    /// Replace the running program with an edited one without restarting:
    /// playback continues at the same musical position.
    pub fn update(&mut self, tl: Arc<Timeline>) -> Result<(), EngineError> {
        if tl.sample_rate() != self.sample_rate {
            return Err(EngineError::Program(ProgramError::SampleRate));
        }
        self.send(Command::Retarget(Box::new(Sequencer::new(tl, 0))))
    }

    pub fn stop(&mut self) -> Result<(), EngineError> {
        self.send(Command::Stop)
    }

    pub fn set_master_gain(&mut self, g: f32) -> Result<(), EngineError> {
        self.send(Command::MasterGain(g))
    }

    pub fn set_layer_mute(&mut self, layer: u8, muted: bool) -> Result<(), EngineError> {
        self.send(Command::LayerMute { layer, muted })
    }

    pub fn set_layer_gain(&mut self, layer: u8, gain: f32) -> Result<(), EngineError> {
        self.send(Command::LayerGain { layer, gain })
    }

    /// Drain click notifications (for visuals).
    pub fn poll_click(&mut self) -> Option<Event> {
        self.clicks.pop().ok()
    }
}
