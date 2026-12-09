//! The song `Player`: a client of the shared audio host. Swift sends messages and reads atomics.

use std::sync::atomic::Ordering;
use std::sync::Arc;

use crate::host::{host, Msg};
use crate::TabDocument;

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct TransportState {
    pub playing: bool,
    pub finished: bool,
    /// Seconds rendered so far (score time at the current speed).
    pub position: f64,
    /// Output latency the driver reports; subtract it to get what is heard now.
    pub latency: f64,
    pub sample_rate: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum SoundKind {
    /// GeneralUser GS.
    Realistic,
    /// TimGM6mb.
    Light,
    /// Built-in plucked string.
    Synthetic,
}

#[derive(uniffi::Object)]
pub struct Player {}

#[uniffi::export]
impl Player {
    /// `sound_dir`: folder with GeneralUser-GS.sf2 and TimGM6mb.sf2 (the app's Resources).
    /// The stream opens on the first play, load or metronome start.
    #[uniffi::constructor]
    pub fn new(sound_dir: String) -> Arc<Player> {
        host().post(Msg::SoundDir(sound_dir));
        Arc::new(Player {})
    }

    /// Load a document, keeping play state; `at` = seconds to start from.
    pub fn load(&self, doc: Arc<TabDocument>, at: f64) { host().post(Msg::Load { doc, at }); }
    pub fn play(&self) { host().post(Msg::Play); }
    pub fn pause(&self) { host().post(Msg::Pause); }
    pub fn seek(&self, seconds: f64) { host().post(Msg::Seek(seconds)); }
    pub fn set_click(&self, on: bool) { host().post(Msg::Click(on)); }
    pub fn set_mutes(&self, muted: Vec<bool>) { host().post(Msg::Mutes(muted)); }
    /// Volume per track, 0…1 (1 = as written).
    pub fn set_volumes(&self, volumes: Vec<f32>) { host().post(Msg::Volumes(volumes)); }
    /// The song click's volume, 0…1.
    pub fn set_click_volume(&self, volume: f32) { host().post(Msg::ClickVolume(volume)); }
    pub fn set_sound(&self, kind: SoundKind) { host().post(Msg::Sound(kind)); }
    /// Loop between two playback times in seconds; `None` clears.
    pub fn set_loop(&self, start: Option<f64>, end: Option<f64>) {
        host().post(Msg::Loop(start.zip(end).filter(|(a, b)| b > a)));
    }

    pub fn state(&self) -> TransportState {
        let g = host().song.lock().unwrap();
        match g.as_ref() {
            Some(s) => {
                let sr = s.sample_rate.load(Ordering::Relaxed).max(1);
                TransportState {
                    playing: s.playing.load(Ordering::Relaxed),
                    finished: s.finished.load(Ordering::Relaxed),
                    position: s.position.load(Ordering::Relaxed) as f64 / sr as f64,
                    latency: s.latency_ns.load(Ordering::Relaxed) as f64 * 1e-9,
                    sample_rate: sr,
                }
            }
            None => TransportState { playing: false, finished: false, position: 0.0, latency: 0.0, sample_rate: 0 },
        }
    }

    /// Latest problem to show the user, cleared when read.
    pub fn take_error(&self) -> Option<String> { host().error.lock().unwrap().take() }
}

impl Drop for Player {
    fn drop(&mut self) { host().post(Msg::Unload); }
}
