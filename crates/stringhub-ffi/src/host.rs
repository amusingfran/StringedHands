//! The Hub's one audio output, owned by one control thread for the whole process (CoreAudio streams
//! are not `Send`). Two independent clients talk to it: the song `Player` and the `MetronomeEngine`
//! (decision 17). Neither sends commands that touch the other's state; they only share the stream.

use std::collections::VecDeque;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use audio_engine::output::{choose, Notice, OutputPrefs, OutputProvider, SystemProvider};
use audio_engine::{Command, Engine, Instrument, Score, Shared};
use metronome_core as core;
use metronome_engine::clock::Discipline;
use metronome_engine::mixer::{Shared as MShared, MAX_LAYERS};

use crate::metronome::{compile, shape_of, Diagnostics, ProgramSpec};
use crate::player::SoundKind;
use crate::{map_at, TabDocument};

pub(crate) enum Msg {
    SoundDir(String),
    Load { doc: Arc<TabDocument>, at: f64 },
    Unload,
    Play,
    Pause,
    Seek(f64),
    Click(bool),
    Mutes(Vec<bool>),
    Volumes(Vec<f32>),
    ClickVolume(f32),
    Loop(Option<(f64, f64)>),
    Sound(SoundKind),
    MPlay(ProgramSpec),
    MUpdate(ProgramSpec),
    MStop,
    MMaster(f32),
    MMute(u8, bool),
    MGain(u8, f32),
    MDiscipline(bool),
    Output(OutputPrefs),
    TestTone,
}

/// Click history per metronome layer, for the UI's phase animation.
pub(crate) const HISTORY: usize = 64;

#[derive(Default)]
pub(crate) struct History {
    pub per_layer: Vec<VecDeque<core::Event>>,
    /// (pulses, subdivision) per section, per layer.
    pub shape: Vec<Vec<(u32, u32)>>,
}

/// What Swift-facing objects read without going through the control thread.
pub(crate) struct Host {
    tx: Mutex<Sender<Msg>>,
    pub song: Mutex<Option<Arc<Shared>>>,
    pub metro: Mutex<Arc<MShared>>,
    pub metro_rate: AtomicU32,
    pub hist: Mutex<History>,
    pub diag: Mutex<Diagnostics>,
    pub error: Mutex<Option<String>>,
}

impl Host {
    pub fn post(&self, m: Msg) { let _ = self.tx.lock().unwrap().send(m); }
}

pub(crate) fn host() -> &'static Host {
    static HOST: OnceLock<&'static Host> = OnceLock::new();
    HOST.get_or_init(|| {
        let (tx, rx) = mpsc::channel();
        let h: &'static Host = Box::leak(Box::new(Host {
            tx: Mutex::new(tx),
            song: Mutex::new(None),
            metro: Mutex::new(Arc::new(MShared::new())),
            metro_rate: AtomicU32::new(48_000),
            hist: Mutex::new(History::default()),
            diag: Mutex::new(Diagnostics::default()),
            error: Mutex::new(None),
        }));
        std::thread::Builder::new()
            .name("stringhub-audio-control".into())
            .spawn(move || {
                // Probing Core Audio takes ~100 ms: do it here, not on the caller's (main) thread.
                let rate = metronome_engine::probe::default_output().nominal_rate;
                if rate > 0.0 { h.metro_rate.store(rate as u32, Ordering::Relaxed); }
                control(rx, h)
            })
            .expect("audio control thread");
        h
    })
}

struct Ctl {
    host: &'static Host,
    engine: Option<Engine>,
    prefs: OutputPrefs,
    // Song.
    doc: Option<Arc<TabDocument>>,
    sound: SoundKind,
    sound_dir: String,
    click: bool,
    click_volume: f32,
    mutes: Vec<bool>,
    volumes: Vec<f32>,
    looping: Option<(f64, f64)>,
    playing: bool,
    // Metronome.
    program: Option<ProgramSpec>,
    m_playing: bool,
    m_master: f32,
    m_mutes: [bool; MAX_LAYERS],
    m_gains: [f32; MAX_LAYERS],
    discipline: bool,
    pll: Option<Discipline>,
    last_clock: Instant,
    reopens: u32,
    last_event: String,
}

impl Ctl {
    fn sr(&self) -> u32 { self.engine.as_ref().map_or(48_000, |e| e.sample_rate()) }

    fn position(&self) -> f64 { self.engine.as_ref().map_or(0.0, |e| e.position_secs()) }

    fn error(&self, e: String) { *self.host.error.lock().unwrap() = Some(e); }

    /// The engine clears `finished` only when its callback handles Play; clear it now so the UI never
    /// reads a stale "finished" right after asking to play again.
    fn clear_finished(&self) {
        if let Some(e) = &self.engine {
            e.shared.finished.store(false, std::sync::atomic::Ordering::Relaxed);
        }
    }

    /// Logs (stderr) how the audio callback behaved since the last report: a late callback means
    /// the device probably played silence (a dropout, heard as a crackle).
    fn report_timing(&self) {
        if let Some(e) = &self.engine {
            let s = &e.shared;
            use std::sync::atomic::Ordering::Relaxed;
            eprintln!(
                "audio timing: {} callbacks, {} late, longest render {:.2} ms, largest buffer {} frames at {} Hz",
                s.callbacks.swap(0, Relaxed),
                s.late_callbacks.swap(0, Relaxed),
                s.max_render_ns.swap(0, Relaxed) as f64 / 1e6,
                s.max_frames.swap(0, Relaxed),
                e.sample_rate()
            );
        }
    }

    fn instrument(&self) -> Instrument {
        let sr = self.sr();
        let file = match self.sound {
            SoundKind::Realistic => Some("GeneralUser-GS.sf2"),
            SoundKind::Light => Some("TimGM6mb.sf2"),
            SoundKind::Synthetic => None,
        };
        match file.map(|f| std::path::Path::new(&self.sound_dir).join(f)) {
            Some(p) if p.exists() => Instrument::sound_font(&p, sr).unwrap_or_else(|e| {
                self.error(format!("SoundFont: {e}"));
                Instrument::pluck(sr)
            }),
            _ => Instrument::pluck(sr),
        }
    }

    fn send(&mut self, c: Command) {
        if let Some(e) = self.engine.as_mut() {
            let _ = e.send(c);
        }
    }

    /// Open the stream and restore the metronome's state on it (the song's is restored by `load_all`).
    fn open(&mut self, reason: &str) {
        self.engine = None;
        let Some(choice) = choose(&SystemProvider, &self.prefs) else {
            self.error("No audio output is available.".into());
            return;
        };
        for n in &choice.notices {
            match n {
                Notice::PinnedMissing { .. } => self.error("The chosen output is not connected; playing through the default output.".into()),
                Notice::PairOutOfRange { asked, .. } => {
                    self.error(format!("This output has no channels {}/{}; playing through 1/2.", asked + 1, asked + 2))
                }
            }
        }
        match Engine::open(choice) {
            Ok(mut e) => {
                *self.host.song.lock().unwrap() = Some(e.shared.clone());
                *self.host.metro.lock().unwrap() = e.metro.shared.clone();
                self.host.metro_rate.store(e.sample_rate(), Ordering::Relaxed);
                self.host.hist.lock().unwrap().per_layer.clear();
                let _ = e.metro.set_master_gain(self.m_master);
                for i in 0..MAX_LAYERS {
                    if self.m_mutes[i] {
                        let _ = e.metro.set_layer_mute(i as u8, true);
                    }
                    if self.m_gains[i] != 1.0 {
                        let _ = e.metro.set_layer_gain(i as u8, self.m_gains[i]);
                    }
                }
                self.pll = Some(Discipline::new(e.sample_rate()));
                self.engine = Some(e);
                self.last_event = reason.to_string();
                if self.m_playing {
                    self.start_program(false);
                }
            }
            Err(e) => self.error(format!("Audio: {e}")),
        }
        self.write_diag();
    }

    /// (Re)send everything the song transport needs, opening the stream if there is none.
    fn load_all(&mut self, at: f64) {
        if self.engine.is_none() {
            self.open("audio output opened");
        }
        let sr = self.sr();
        let inst = self.instrument();
        self.send(Command::Instrument(Box::new(inst)));
        if let Some(doc) = self.doc.clone() {
            let map = map_at(&doc.song, doc.speed());
            let score = Score::build(&doc.song, &map, sr, None);
            self.send(Command::Load(Box::new(score)));
        }
        self.send(Command::ClickGain(self.click_gain()));
        for (i, m) in self.mutes.clone().into_iter().enumerate() {
            self.send(Command::Mute { track: i as u8, muted: m });
        }
        for (i, g) in self.volumes.clone().into_iter().enumerate() {
            self.send(Command::Volume { track: i as u8, gain: g });
        }
        let lp = self.looping.map(|(a, b)| ((a * sr as f64) as u64, (b * sr as f64) as u64));
        self.send(Command::Loop(lp));
        self.send(Command::Seek((at.max(0.0) * sr as f64) as u64));
        if self.playing {
            self.send(Command::Play);
        }
    }

    /// The song click's level: 0.6 at the default volume, silent when off.
    fn click_gain(&self) -> f32 { if self.click { 0.6 * self.click_volume } else { 0.0 } }

    fn ensure_running(&mut self) {
        if self.engine.is_none() {
            let at = 0.0;
            self.load_all(at);
        }
        if let Some(e) = self.engine.as_mut() {
            if let Err(err) = e.resume() {
                let msg = err.to_string();
                self.error(msg);
            }
        }
    }

    fn start_program(&mut self, retarget: bool) {
        let (Some(e), Some(p)) = (self.engine.as_mut(), self.program.as_ref()) else { return };
        let Ok(t) = compile(p, e.sample_rate()) else { return };
        self.host.hist.lock().unwrap().shape = shape_of(&t);
        let _ = if retarget { e.metro.update(t) } else { e.metro.play(t) };
    }

    fn handle(&mut self, m: Msg) {
        match m {
            Msg::SoundDir(d) => self.sound_dir = d,
            Msg::Load { doc, at } => {
                self.doc = Some(doc);
                self.load_all(at);
            }
            Msg::Unload => {
                self.doc = None;
                self.playing = false;
                self.send(Command::Pause);
            }
            Msg::Play => {
                self.playing = true;
                self.ensure_running();
                self.clear_finished();
                self.send(Command::Play);
            }
            Msg::Pause => {
                self.playing = false;
                self.send(Command::Pause);
                self.report_timing();
            }
            Msg::Seek(s) => {
                self.clear_finished();
                let sr = self.sr();
                self.send(Command::Seek((s.max(0.0) * sr as f64) as u64));
            }
            Msg::Click(on) => {
                self.click = on;
                self.send(Command::ClickGain(self.click_gain()));
            }
            Msg::ClickVolume(v) => {
                self.click_volume = v.clamp(0.0, 1.5);
                self.send(Command::ClickGain(self.click_gain()));
            }
            Msg::Volumes(v) => {
                for (i, &g) in v.iter().enumerate() {
                    if self.volumes.get(i) != Some(&g) {
                        self.send(Command::Volume { track: i as u8, gain: g });
                    }
                }
                self.volumes = v;
            }
            Msg::Mutes(m) => {
                for (i, &x) in m.iter().enumerate() {
                    self.send(Command::Mute { track: i as u8, muted: x });
                }
                self.mutes = m;
            }
            Msg::Loop(l) => {
                self.looping = l;
                let sr = self.sr() as f64;
                self.send(Command::Loop(l.map(|(a, b)| ((a * sr) as u64, (b * sr) as u64))));
            }
            Msg::Sound(k) => {
                self.sound = k;
                if self.engine.is_some() {
                    let inst = self.instrument();
                    self.send(Command::Instrument(Box::new(inst)));
                }
            }
            Msg::MPlay(p) => {
                self.program = Some(p);
                self.m_playing = true;
                self.ensure_running();
                if let Some(pll) = self.pll.as_mut() {
                    pll.reset();
                }
                self.start_program(false);
            }
            Msg::MUpdate(p) => {
                self.program = Some(p);
                if self.m_playing {
                    self.start_program(true);
                }
            }
            Msg::MStop => {
                self.m_playing = false;
                if let Some(e) = self.engine.as_mut() {
                    let _ = e.metro.stop();
                }
            }
            Msg::MMaster(g) => {
                self.m_master = g;
                if let Some(e) = self.engine.as_mut() {
                    let _ = e.metro.set_master_gain(g);
                }
            }
            Msg::MMute(l, m) => {
                if let Some(x) = self.m_mutes.get_mut(l as usize) {
                    *x = m;
                }
                if let Some(e) = self.engine.as_mut() {
                    let _ = e.metro.set_layer_mute(l, m);
                }
            }
            Msg::MGain(l, g) => {
                if let Some(x) = self.m_gains.get_mut(l as usize) {
                    *x = g;
                }
                if let Some(e) = self.engine.as_mut() {
                    let _ = e.metro.set_layer_gain(l, g);
                }
            }
            Msg::Output(p) => {
                if p != self.prefs {
                    self.prefs = p;
                    if self.engine.is_some() {
                        let at = (self.position() - 0.05).max(0.0);
                        self.engine = None;
                        self.load_all(at);
                        if !self.playing && !self.m_playing {
                            if let Some(e) = self.engine.as_mut() {
                                e.suspend();
                            }
                        }
                    }
                }
            }
            Msg::TestTone => {
                // Four clicks on the current output, only if the metronome is not in use.
                if !self.m_playing {
                    self.ensure_running();
                    if let Some(e) = self.engine.as_mut() {
                        let mut p = core::Program::simple(120_000, 4);
                        p.looping = false;
                        if let Ok(t) = core::Timeline::new(p, e.sample_rate()) {
                            let _ = e.metro.play(Arc::new(t));
                        }
                    }
                }
            }
            Msg::MDiscipline(on) => {
                self.discipline = on;
                if let Some(p) = self.pll.as_mut() {
                    p.reset();
                }
            }
        }
    }

    fn drain_clicks(&mut self) {
        let Some(e) = self.engine.as_mut() else { return };
        e.metro.collect_garbage();
        let mut h = self.host.hist.lock().unwrap();
        while let Some(ev) = e.metro.poll_click() {
            let li = ev.layer as usize;
            if li >= MAX_LAYERS {
                continue;
            }
            if h.per_layer.len() <= li {
                h.per_layer.resize_with(li + 1, VecDeque::new);
            }
            let q = &mut h.per_layer[li];
            if q.len() >= HISTORY {
                q.pop_front();
            }
            q.push_back(ev);
        }
    }

    /// Hold the metronome on the computer's clock (Polymeter's clock discipline).
    fn clock(&mut self) {
        let (Some(e), Some(pll)) = (self.engine.as_ref(), self.pll.as_mut()) else { return };
        let step = pll.observe(e.metro.clock());
        e.metro.set_clock_step(if self.discipline { step } else { 1.0 });
    }

    fn write_diag(&mut self) {
        let mut d = self.host.diag.lock().unwrap();
        d.reopens = self.reopens;
        d.last_event = self.last_event.clone();
        d.running = self.engine.as_ref().is_some_and(|e| !e.is_suspended());
        if let Some(st) = self.pll.as_ref().map(|p| p.state()) {
            d.drift_ppm = st.device_ppm;
            d.measured_over_s = st.span_s;
            d.clock_locked = st.locked && self.discipline;
            d.phase_ms = st.phase_ms;
        }
        if let Some(e) = self.engine.as_ref() {
            let s = e.metro.shared.clone();
            d.device_name = e.device_name().to_string();
            d.sample_rate = e.sample_rate();
            d.measured_rate = e.sample_rate() as f64 * (1.0 + d.drift_ppm / 1e6);
            d.device_rate = metronome_engine::probe::default_output().nominal_rate;
            d.buffer_frames = s.buffer_frames.load(Ordering::Relaxed) as u32;
            d.output_latency_ms = (s.latency_ns.load(Ordering::Relaxed) + s.device_latency_ns.load(Ordering::Relaxed)) as f32 / 1e6;
            d.bluetooth = e.opened_on().bluetooth;
            d.late_callbacks = s.late_callbacks.load(Ordering::Relaxed);
            d.max_gap_ms = s.max_gap_ns.load(Ordering::Relaxed) as f32 / 1e6;
        }
    }
}

fn control(rx: Receiver<Msg>, host: &'static Host) {
    let mut c = Ctl {
        host,
        engine: None,
        prefs: OutputPrefs::default(),
        doc: None,
        sound: SoundKind::Realistic,
        sound_dir: String::new(),
        click: false,
        mutes: vec![],
        volumes: vec![],
        click_volume: 1.0,
        looping: None,
        playing: false,
        program: None,
        m_playing: false,
        m_master: 0.8,
        m_mutes: [false; MAX_LAYERS],
        m_gains: [1.0; MAX_LAYERS],
        discipline: true,
        pll: None,
        last_clock: Instant::now(),
        reopens: 0,
        last_event: String::new(),
    };
    let mut last_health = Instant::now();
    loop {
        // Nothing sounding (no stream, or suspended): block until a message. Song only: wake twice a
        // second to watch the device. Metronome running: every 10 ms, to keep its click history fresh
        // for the UI and feed the clock discipline.
        let wait = match c.engine.as_ref() {
            Some(e) if !e.is_suspended() => Some(if c.m_playing { 10 } else { 500 }),
            _ => None,
        };
        let msg = match wait {
            Some(ms) => match rx.recv_timeout(Duration::from_millis(ms)) {
                Ok(m) => Some(m),
                Err(mpsc::RecvTimeoutError::Timeout) => None,
                Err(mpsc::RecvTimeoutError::Disconnected) => break,
            },
            None => match rx.recv() {
                Ok(m) => Some(m),
                Err(_) => break,
            },
        };
        if let Some(m) = msg {
            c.handle(m);
        }
        c.drain_clicks();
        if c.m_playing && c.last_clock.elapsed() >= Duration::from_millis(250) {
            c.last_clock = Instant::now();
            c.clock();
        }
        if last_health.elapsed() < Duration::from_millis(500) {
            continue;
        }
        last_health = Instant::now();
        let Some(e) = c.engine.as_mut() else { continue };
        if e.is_suspended() {
            continue;
        }
        if let Some(why) = e.stale(c.prefs.pinned_uid.is_none()) {
            // Reopen on the new device or rate; the song continues from the same position and the
            // metronome restarts its program.
            let at = (c.position() - 0.05).max(0.0);
            c.engine = None;
            c.reopens += 1;
            c.last_event = format!("{why:?}");
            c.load_all(at);
        } else if !c.playing && !c.m_playing && e.idle() {
            // Nothing sounds and the fade-outs have rendered: stop the callback (no CPU).
            e.suspend();
        }
        c.write_diag();
    }
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct OutputInfo {
    pub uid: String,
    pub name: String,
    pub channels: u16,
    pub sample_rate: u32,
    pub is_default: bool,
}

/// Output devices as the system reports them now.
#[uniffi::export]
pub fn list_outputs() -> Vec<OutputInfo> {
    SystemProvider
        .devices()
        .into_iter()
        .map(|d| OutputInfo { uid: d.uid, name: d.name, channels: d.channels, sample_rate: d.sample_rate, is_default: d.is_default })
        .collect()
}

/// Where the Hub plays: `uid` None = follow the system default; `first_channel` 0 = 1/2, 2 = 3/4…
#[uniffi::export]
pub fn set_output(uid: Option<String>, first_channel: u16) {
    host().post(Msg::Output(OutputPrefs { pinned_uid: uid, first_channel }));
}

/// Four clicks on the current output (Settings › Audio). Does nothing while the metronome plays.
#[uniffi::export]
pub fn play_test_tone() { host().post(Msg::TestTone); }
