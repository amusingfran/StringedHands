//! The live output: one cpal stream for everything the Hub plays. Opened at the device's own rate and
//! buffer, never exclusive, never touching the system volume.

use std::sync::atomic::Ordering;
use std::sync::Arc;

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use rtrb::{Consumer, Producer, RingBuffer};

use crate::metro::{metronome, MetroLink, Renderer};
use crate::output::Choice;
use crate::transport::{Command, Garbage, Shared, Transport};

#[derive(Debug)]
pub enum EngineError {
    NoDevice,
    Config(String),
    Stream(String),
    QueueFull,
}

impl std::fmt::Display for EngineError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result { write!(f, "{self:?}") }
}
impl std::error::Error for EngineError {}

pub struct Engine {
    _stream: cpal::Stream,
    suspended: bool,
    commands: Producer<Command>,
    garbage: Consumer<Garbage>,
    pub shared: Arc<Shared>,
    /// The metronome's own queues and clock (decision 17: independent of the song).
    pub metro: MetroLink,
    pub choice: Choice,
    sample_rate: u32,
    opened_on: metronome_engine::probe::OutputInfo,
}

/// Why the stream should be reopened.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stale { StreamError, DefaultChanged, RateChanged }


impl Engine {
    pub fn open(choice: Choice) -> Result<Engine, EngineError> {
        let host = cpal::default_host();
        let device = host
            .output_devices()
            .map_err(|e| EngineError::Config(e.to_string()))?
            .filter(|d| d.name().ok().as_deref() == Some(choice.device.name.as_str()))
            .nth(choice.device.uid.rsplit_once('#').and_then(|(_, n)| n.parse().ok()).unwrap_or(0))
            .ok_or(EngineError::NoDevice)?;
        let supported = device.default_output_config().map_err(|e| EngineError::Config(e.to_string()))?;
        if supported.sample_format() != cpal::SampleFormat::F32 {
            return Err(EngineError::Config(format!("unsupported sample format {:?}", supported.sample_format())));
        }
        let sample_rate = supported.sample_rate().0;
        let channels = supported.channels() as usize;
        let first = choice.first_channel as usize;
        let config: cpal::StreamConfig = supported.into();

        let (tx, rx) = RingBuffer::new(256);
        let (gtx, grx) = RingBuffer::new(16);
        let shared = Arc::new(Shared::default());
        let transport = Transport::new(sample_rate, rx, gtx, shared.clone());
        let opened_on = metronome_engine::probe::default_output();
        let (mixer, metro) = metronome(sample_rate, opened_on.latency_frames);
        let mut renderer = Renderer::new(transport, mixer);
        let mshared = metro.shared.clone();
        let lat = shared.clone();
        let err = shared.clone();
        let diag = shared.clone();
        let stream = device
            .build_output_stream(
                &config,
                move |data: &mut [f32], info: &cpal::OutputCallbackInfo| {
                    let host = mshared.epoch.elapsed().as_nanos() as u64;
                    renderer.render(data, channels, first, host);
                    let done = mshared.epoch.elapsed().as_nanos() as u64;
                    let frames = (data.len() / channels.max(1)) as u64;
                    let prev = diag.last_callback_ns.swap(host, Ordering::Relaxed);
                    let span = frames * 1_000_000_000 / sample_rate.max(1) as u64;
                    diag.callbacks.fetch_add(1, Ordering::Relaxed);
                    if diag.playing.load(Ordering::Relaxed) && prev != 0 && host.saturating_sub(prev) > span * 3 / 2 {
                        diag.late_callbacks.fetch_add(1, Ordering::Relaxed);
                    }
                    diag.max_render_ns.fetch_max(done - host, Ordering::Relaxed);
                    diag.max_frames.fetch_max(frames, Ordering::Relaxed);
                    let ts = info.timestamp();
                    if let Some(d) = ts.playback.duration_since(&ts.callback) {
                        lat.latency_ns.store(d.as_nanos() as u64, Ordering::Relaxed);
                        mshared.latency_ns.store(d.as_nanos() as u64, Ordering::Relaxed);
                    }
                },
                move |e| {
                    eprintln!("audio stream error: {e}");
                    err.stream_error.store(true, Ordering::Relaxed);
                },
                None,
            )
            .map_err(|e| EngineError::Stream(e.to_string()))?;
        stream.play().map_err(|e| EngineError::Stream(e.to_string()))?;
        Ok(Engine {
            _stream: stream,
            suspended: false,
            commands: tx,
            garbage: grx,
            shared,
            metro,
            choice,
            sample_rate,
            opened_on,
        })
    }

    pub fn sample_rate(&self) -> u32 { self.sample_rate }

    /// Stop the device callback while nothing plays, so a paused Hub costs no CPU.
    /// Commands sent meanwhile wait in the queue and apply on `resume`.
    pub fn suspend(&mut self) {
        if !self.suspended && self._stream.pause().is_ok() {
            self.suspended = true;
        }
    }

    pub fn resume(&mut self) -> Result<(), EngineError> {
        if self.suspended {
            self._stream.play().map_err(|e| EngineError::Stream(e.to_string()))?;
            self.suspended = false;
        }
        Ok(())
    }

    pub fn is_suspended(&self) -> bool { self.suspended }

    /// Neither the song nor the metronome is sounding: the stream may be suspended.
    pub fn idle(&self) -> bool { !self.shared.playing.load(Ordering::Relaxed) && !self.metro.playing() }

    pub fn device_name(&self) -> &str { &self.choice.device.name }

    pub fn opened_on(&self) -> &metronome_engine::probe::OutputInfo { &self.opened_on }

    pub fn send(&mut self, c: Command) -> Result<(), EngineError> {
        while self.garbage.pop().is_ok() {}
        self.commands.push(c).map_err(|_| EngineError::QueueFull)
    }

    pub fn position_secs(&self) -> f64 {
        self.shared.position.load(Ordering::Relaxed) as f64 / self.sample_rate as f64
    }

    /// Seconds between rendering a sample and hearing it, as the driver reports.
    pub fn latency_secs(&self) -> f64 { self.shared.latency_ns.load(Ordering::Relaxed) as f64 * 1e-9 }

    /// Check whether the stream must be reopened (call from the control thread, e.g. once a second).
    pub fn stale(&self, following_default: bool) -> Option<Stale> {
        if self.shared.stream_error.load(Ordering::Relaxed) {
            return Some(Stale::StreamError);
        }
        let now = metronome_engine::probe::default_output();
        if following_default && now.device_id != 0 && self.opened_on.device_id != 0 && now.device_id != self.opened_on.device_id {
            return Some(Stale::DefaultChanged);
        }
        if following_default && now.nominal_rate > 0.0 && (now.nominal_rate - self.sample_rate as f64).abs() > 0.5 {
            return Some(Stale::RateChanged);
        }
        None
    }
}
