use stringhub_ffi::*;

fn corpus(name: &str) -> Option<String> {
    let p = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../corpus/gpx").join(name);
    p.exists().then(|| p.to_string_lossy().into_owned())
}

#[test]
fn cursor_moves_forward_through_a_whole_song_in_both_views() {
    let Some(path) = corpus("06 ERRA - DRIFT GP.gpx") else { return };
    let doc = TabDocument::open(path).unwrap();
    for view in [ViewKind::Tab, ViewKind::TabRhythm] {
        for mode in [LayoutMode::Page, LayoutMode::Line] {
            let info = doc.layout(0, view, mode, 1000.0, 1.0);
            assert!(!info.systems.is_empty());
            let total = doc.duration();
            let mut last: Option<CursorInfo> = None;
            let mut t = 0.0;
            while t < total {
                let c = doc.cursor_at(t).expect("cursor");
                assert!(c.band_x <= c.x + 0.5 && c.x <= c.band_x + c.band_w + 20.0, "{c:?}");
                if let Some(l) = last {
                    // Forward in the same system, or a later/earlier system (repeats jump back): never NaN.
                    assert!(c.x.is_finite() && (c.system != l.system || c.bar != l.bar || c.x >= l.x - 0.01));
                }
                last = Some(c);
                t += 0.05;
            }
        }
    }
}

#[test]
fn click_to_seek_lands_in_the_clicked_bar() {
    let Some(path) = corpus("06 ERRA - DRIFT GP.gpx") else { return };
    let doc = TabDocument::open(path).unwrap();
    let info = doc.layout(0, ViewKind::Tab, LayoutMode::Page, 1000.0, 1.0);
    let s = &info.systems[3];
    let secs = doc.seconds_at_point(s.x + s.width / 2.0, (s.staff_top + s.staff_bottom) / 2.0).unwrap();
    let c = doc.cursor_at(secs + 0.001).unwrap();
    assert_eq!(c.system, 3);
    assert!(c.bar > s.first_bar && c.bar <= s.end_bar);
}

#[test]
fn speed_scales_duration() {
    let Some(path) = corpus("06 ERRA - DRIFT GP.gpx") else { return };
    let doc = TabDocument::open(path).unwrap();
    let d = doc.duration();
    doc.set_speed(0.5);
    assert!((doc.duration() - 2.0 * d).abs() < 1e-6);
}
