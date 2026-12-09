//! Output-device policy against a simulated provider (section 1.1 matrix).

use audio_engine::output::*;

fn dev(uid: &str, name: &str, ch: u16, sr: u32, default: bool) -> OutputDevice {
    OutputDevice { uid: uid.into(), name: name.into(), channels: ch, sample_rate: sr, is_default: default }
}

fn provider(list: Vec<OutputDevice>) -> SimulatedProvider {
    SimulatedProvider { list: std::cell::RefCell::new(list) }
}

#[test]
fn follows_the_system_default() {
    let p = provider(vec![dev("a", "Built-in", 2, 48_000, false), dev("b", "Interface", 8, 96_000, true)]);
    let c = choose(&p, &OutputPrefs::default()).unwrap();
    assert_eq!(c.device.uid, "b");
    assert_eq!(c.device.sample_rate, 96_000); // read, never set
    // Default changes: the next choice follows it.
    p.list.borrow_mut()[0].is_default = true;
    p.list.borrow_mut()[1].is_default = false;
    assert_eq!(choose(&p, &OutputPrefs::default()).unwrap().device.uid, "a");
}

#[test]
fn pinned_device_wins_and_missing_pin_falls_back_with_notice() {
    let p = provider(vec![dev("a", "Built-in", 2, 44_100, true), dev("b", "Interface", 4, 48_000, false)]);
    let prefs = OutputPrefs { pinned_uid: Some("b".into()), first_channel: 2 };
    let c = choose(&p, &prefs).unwrap();
    assert_eq!((c.device.uid.as_str(), c.first_channel), ("b", 2));
    assert!(c.notices.is_empty());
    p.list.borrow_mut().remove(1); // unplugged
    let c = choose(&p, &prefs).unwrap();
    assert_eq!(c.device.uid, "a");
    assert!(c.notices.contains(&Notice::PinnedMissing { uid: "b".into() }));
    assert!(c.notices.contains(&Notice::PairOutOfRange { asked: 2, channels: 2 }));
    assert_eq!(c.first_channel, 0);
}

#[test]
fn duplicate_names_are_told_apart_by_uid() {
    let p = provider(vec![dev("x1", "USB Audio", 2, 48_000, true), dev("x2", "USB Audio", 2, 44_100, false)]);
    let c = choose(&p, &OutputPrefs { pinned_uid: Some("x2".into()), first_channel: 0 }).unwrap();
    assert_eq!(c.device.sample_rate, 44_100);
}

#[test]
fn mono_and_empty() {
    let p = provider(vec![dev("m", "Mono", 1, 22_050, true)]);
    let c = choose(&p, &OutputPrefs { pinned_uid: None, first_channel: 2 }).unwrap();
    assert_eq!(c.first_channel, 0);
    assert!(choose(&provider(vec![]), &OutputPrefs::default()).is_none());
}

#[test]
fn routing_puts_the_pair_where_asked_and_silences_the_rest() {
    let stereo = [0.1, 0.2, 0.3, 0.4];
    let mut out = [9.0f32; 8];
    route(&stereo, &mut out, 4, 2);
    assert_eq!(out, [0.0, 0.0, 0.1, 0.2, 0.0, 0.0, 0.3, 0.4]);
    let mut mono = [9.0f32; 2];
    route(&stereo, &mut mono, 1, 0);
    assert!((mono[0] - 0.15).abs() < 1e-6 && (mono[1] - 0.35).abs() < 1e-6);
}
