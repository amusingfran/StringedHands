//! Output devices behind a trait, so device policy is tested with a simulated provider.
//! Nothing here assumes a brand, channel count, sample rate or latency: it is all read from the system.

#[derive(Debug, Clone, PartialEq)]
pub struct OutputDevice {
    /// Stable identifier. Settings remember this, never the name.
    pub uid: String,
    /// Shown to the user; may repeat across devices.
    pub name: String,
    pub channels: u16,
    /// The rate the device runs at now. The Hub never changes it.
    pub sample_rate: u32,
    pub is_default: bool,
}

/// What the user chose in Settings › Audio.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct OutputPrefs {
    /// `None` = follow the system default output.
    pub pinned_uid: Option<String>,
    /// First channel of the output pair, 0-based (0 = 1/2, 2 = 3/4…).
    pub first_channel: u16,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Notice {
    /// The pinned device is missing; playing on the default and keeping the preference.
    PinnedMissing { uid: String },
    /// The chosen pair does not exist on this device; using 1/2.
    PairOutOfRange { asked: u16, channels: u16 },
}

#[derive(Debug, Clone, PartialEq)]
pub struct Choice {
    pub device: OutputDevice,
    pub first_channel: u16,
    pub notices: Vec<Notice>,
}

pub trait OutputProvider {
    fn devices(&self) -> Vec<OutputDevice>;
}

/// Pick the device and channel pair for `prefs`. `None` only when there is no output at all.
pub fn choose(provider: &dyn OutputProvider, prefs: &OutputPrefs) -> Option<Choice> {
    let devices = provider.devices();
    let mut notices = Vec::new();
    let pinned = prefs.pinned_uid.as_ref().and_then(|uid| {
        let d = devices.iter().find(|d| &d.uid == uid).cloned();
        if d.is_none() {
            notices.push(Notice::PinnedMissing { uid: uid.clone() });
        }
        d
    });
    let device = pinned
        .or_else(|| devices.iter().find(|d| d.is_default).cloned())
        .or_else(|| devices.first().cloned())?;
    let mut first_channel = prefs.first_channel;
    // Mono devices use channel 0 only; otherwise the pair must fit.
    if device.channels == 0 || (first_channel > 0 && first_channel + 1 >= device.channels) {
        if first_channel != 0 {
            notices.push(Notice::PairOutOfRange { asked: first_channel, channels: device.channels });
        }
        first_channel = 0;
    }
    Some(Choice { device, first_channel, notices })
}

/// Copy a stereo interleaved block into a device buffer of `channels` channels at `first_channel`,
/// silencing every other channel. Mono devices get the average.
pub fn route(stereo: &[f32], out: &mut [f32], channels: usize, first_channel: usize) {
    for (f, frame) in out.chunks_exact_mut(channels).enumerate() {
        frame.fill(0.0);
        let (l, r) = (stereo[2 * f], stereo[2 * f + 1]);
        if channels == 1 {
            frame[0] = 0.5 * (l + r);
        } else {
            frame[first_channel] = l;
            frame[first_channel + 1] = r;
        }
    }
}

/// A fake provider for tests: any list of devices, changed at will.
#[derive(Default)]
pub struct SimulatedProvider {
    pub list: std::cell::RefCell<Vec<OutputDevice>>,
}

impl OutputProvider for SimulatedProvider {
    fn devices(&self) -> Vec<OutputDevice> { self.list.borrow().clone() }
}

/// Core Audio through cpal.
pub struct SystemProvider;

impl OutputProvider for SystemProvider {
    fn devices(&self) -> Vec<OutputDevice> {
        use cpal::traits::{DeviceTrait, HostTrait};
        let host = cpal::default_host();
        let default_name = host.default_output_device().and_then(|d| d.name().ok());
        let mut out: Vec<OutputDevice> = Vec::new();
        let Ok(devs) = host.output_devices() else { return out };
        for d in devs {
            let Ok(name) = d.name() else { continue };
            let Ok(cfg) = d.default_output_config() else { continue };
            // cpal 0.16 exposes no Core Audio UID; until Settings › Audio reads it (Fase 2), the id is the
            // name plus its occurrence number, which is stable while devices stay connected.
            let n = out.iter().filter(|o| o.name == name).count();
            out.push(OutputDevice {
                uid: if n == 0 { name.clone() } else { format!("{name}#{n}") },
                is_default: default_name.as_deref() == Some(name.as_str()) && n == 0,
                name,
                channels: cfg.channels(),
                sample_rate: cfg.sample_rate().0,
            });
        }
        out
    }
}
