//! GPIF (the XML inside `.gpx` and `.gp`) → `Song`.
//! Unknown or broken pieces are skipped with a warning; the parser never fails on content.

use std::collections::HashMap;

use crate::dom::{self, El};
use crate::model::*;
use crate::Error;

fn ids(parent: Option<&El>) -> HashMap<&str, &El> {
    parent
        .map(|p| p.children.iter().filter_map(|c| c.attr("id").map(|id| (id, c))).collect())
        .unwrap_or_default()
}

fn id_list(s: Option<&str>) -> Vec<&str> {
    s.map(|s| s.split_whitespace().collect()).unwrap_or_default()
}

/// First `<Property name=...>` anywhere below `el`.
fn prop<'a>(el: &'a El, name: &str) -> Option<&'a El> {
    for c in &el.children {
        if c.tag == "Property" && c.attr("name") == Some(name) {
            return Some(c);
        }
        if let Some(p) = prop(c, name) {
            return Some(p);
        }
    }
    None
}

fn prop_num<T: std::str::FromStr>(el: &El, name: &str, inner: &str) -> Option<T> {
    prop(el, name)?.text_of(inner)?.parse().ok()
}

fn prop_flag(el: &El, name: &str) -> bool {
    prop(el, name).is_some_and(|p| p.child("Enable").is_some() || p.text_of("Flags").is_some_and(|f| f != "0"))
}

fn note_value(s: &str) -> Option<NoteValue> {
    Some(match s {
        "Whole" => NoteValue::Whole, "Half" => NoteValue::Half, "Quarter" => NoteValue::Quarter,
        "Eighth" => NoteValue::Eighth, "16th" => NoteValue::N16, "32nd" => NoteValue::N32,
        "64th" => NoteValue::N64, "128th" => NoteValue::N128,
        _ => return None,
    })
}

fn target(s: &str) -> Option<Target> {
    Some(match s {
        "Segno" => Target::Segno, "SegnoSegno" => Target::SegnoSegno, "Coda" => Target::Coda,
        "DoubleCoda" => Target::DoubleCoda, "Fine" => Target::Fine, _ => return None,
    })
}

fn jump(s: &str) -> Option<Jump> {
    use Jump::*;
    Some(match s {
        "DaCapo" => DaCapo, "DaCapoAlCoda" => DaCapoAlCoda, "DaCapoAlDoubleCoda" => DaCapoAlDoubleCoda,
        "DaCapoAlFine" => DaCapoAlFine, "DaSegno" => DaSegno, "DaSegnoAlCoda" => DaSegnoAlCoda,
        "DaSegnoAlDoubleCoda" => DaSegnoAlDoubleCoda, "DaSegnoAlFine" => DaSegnoAlFine,
        "DaSegnoSegno" => DaSegnoSegno, "DaSegnoSegnoAlCoda" => DaSegnoSegnoAlCoda,
        "DaSegnoSegnoAlDoubleCoda" => DaSegnoSegnoAlDoubleCoda, "DaSegnoSegnoAlFine" => DaSegnoSegnoAlFine,
        "DaCoda" => DaCoda, "DaDoubleCoda" => DaDoubleCoda, _ => return None,
    })
}

/// GPIF tempo unit → multiplier to quarter-note bpm.
fn tempo_unit(u: Option<&str>) -> f64 {
    match u {
        Some("1") => 0.5, Some("3") => 1.5, Some("4") => 2.0, Some("5") => 3.0, _ => 1.0,
    }
}

pub fn parse(xml: &[u8]) -> Result<Song, Error> {
    let root = dom::parse(xml).map_err(Error::Format)?;
    if root.tag != "GPIF" {
        return Err(Error::Format(format!("expected <GPIF>, found <{}>", root.tag)));
    }
    let mut song = Song::default();
    let w = &mut song.warnings;

    if let Some(s) = root.child("Score") {
        let t = |k: &str| s.text_of(k).unwrap_or("").to_string();
        song.meta = Meta { title: t("Title"), artist: t("Artist"), album: t("Album"), tabber: t("Tabber") };
    }

    // Tempo automations.
    if let Some(autos) = root.path(&["MasterTrack", "Automations"]) {
        for a in autos.children("Automation").filter(|a| a.text_of("Type") == Some("Tempo")) {
            let mut v = a.text_of("Value").unwrap_or("").split_whitespace();
            let (Some(bpm), unit) = (v.next().and_then(|b| b.parse::<f64>().ok()), v.next()) else {
                w.push("tempo automation without value".into());
                continue;
            };
            song.tempos.push(TempoChange {
                bar: a.text_of("Bar").and_then(|b| b.parse().ok()).unwrap_or(0),
                position: a.text_of("Position").and_then(|b| b.parse().ok()).unwrap_or(0.0),
                bpm: bpm * tempo_unit(unit),
                linear: a.text_of("Linear") == Some("true"),
            });
        }
    }
    song.tempos.sort_by(|a, b| (a.bar, a.position).partial_cmp(&(b.bar, b.position)).unwrap());
    if song.tempos.first().is_none_or(|t| t.bar != 0 || t.position > 0.0) {
        song.tempos.insert(0, TempoChange { bar: 0, position: 0.0, bpm: 120.0, linear: false });
        w.push("no tempo at the start; assumed 120 bpm".into());
    }

    let bars = ids(root.child("Bars"));
    let voices = ids(root.child("Voices"));
    let beats = ids(root.child("Beats"));
    let notes = ids(root.child("Notes"));
    let rhythms = ids(root.child("Rhythms"));

    // Tracks.
    let track_els: Vec<&El> = root.child("Tracks").map(|t| t.children("Track").collect()).unwrap_or_default();
    let mut kits: Vec<Vec<KitPiece>> = Vec::new();
    for t in &track_els {
        // GP6 keeps the sound in <GeneralMidi>; GP7 in <MidiConnection> and the first <Sound>.
        let gm = t.child("GeneralMidi");
        let channel: u8 = gm
            .and_then(|g| g.text_of("PrimaryChannel")?.parse().ok())
            .or_else(|| t.path(&["MidiConnection", "PrimaryChannel"])?.text.trim().parse().ok())
            .unwrap_or(0);
        let instrument = t.child("Instrument").and_then(|i| i.attr("ref")).unwrap_or("");
        let set_type = t.path(&["InstrumentSet", "Type"]).map(|e| e.text.trim()).unwrap_or("");
        let percussion = gm.and_then(|g| g.attr("table")) == Some("Percussion")
            || channel == 9
            || instrument.starts_with("drm")
            || set_type == "drumKit";
        let gp7_program = t
            .child("Sounds")
            .and_then(|s| s.children("Sound").next())
            .and_then(|s| s.path(&["MIDI", "Program"]))
            .and_then(|e| e.text.trim().parse().ok());
        kits.push(kit(t));
        let tuning: Vec<u8> = prop(t, "Tuning")
            .and_then(|p| p.text_of("Pitches"))
            .map(|s| s.split_whitespace().filter_map(|x| x.parse().ok()).collect())
            .unwrap_or_default();
        if tuning.is_empty() && !percussion {
            w.push(format!("track '{}' has no tuning", t.text_of("Name").unwrap_or("")));
        }
        song.tracks.push(Track {
            name: t.text_of("Name").unwrap_or("").to_string(),
            instrument: t.path(&["InstrumentSet", "Name"]).map(|e| e.text.trim().to_string()).unwrap_or_default(),
            short_name: t.text_of("ShortName").unwrap_or("").to_string(),
            tuning,
            capo: prop_num(t, "CapoFret", "Fret").unwrap_or(0),
            transpose: t.path(&["PartSounding", "TranspositionPitch"]).and_then(|e| e.text.trim().parse().ok()).unwrap_or(0),
            program: gm.and_then(|g| g.text_of("Program")?.parse().ok()).or(gp7_program).unwrap_or(25),
            channel,
            percussion,
            bars: Vec::new(),
        });
    }

    // Master bars and the per-track bars they point to.
    let mbs: Vec<&El> = root.child("MasterBars").map(|m| m.children("MasterBar").collect()).unwrap_or_default();
    for (mi, mb) in mbs.iter().enumerate() {
        let time_sig = mb
            .text_of("Time")
            .and_then(|t| t.split_once('/'))
            .and_then(|(n, d)| Some((n.trim().parse().ok()?, d.trim().parse().ok()?)))
            .unwrap_or_else(|| {
                song.warnings.push(format!("bar {}: bad time signature; assumed 4/4", mi + 1));
                (4, 4)
            });
        let rep = mb.child("Repeat");
        let rep_end = rep.is_some_and(|r| r.attr("end") == Some("true"));
        let dirs = mb.child("Directions");
        let master = MasterBar {
            time_sig,
            key: mb.path(&["Key", "AccidentalCount"]).and_then(|e| e.text.trim().parse().ok()).unwrap_or(0),
            repeat_start: rep.is_some_and(|r| r.attr("start") == Some("true")),
            repeat_end: rep_end.then(|| rep.and_then(|r| r.attr("count")?.parse().ok()).unwrap_or(2).max(2)),
            alt_endings: id_list(mb.text_of("AlternateEndings")).iter().filter_map(|x| x.parse().ok()).collect(),
            section: mb.child("Section").and_then(|s| {
                let txt = s.text_of("Text").filter(|t| !t.is_empty()).or(s.text_of("Letter"))?;
                (!txt.is_empty()).then(|| txt.to_string())
            }),
            targets: dirs.map(|d| d.children("Target").filter_map(|t| target(t.text.trim())).collect()).unwrap_or_default(),
            jumps: dirs.map(|d| d.children("Jump").filter_map(|j| jump(j.text.trim())).collect()).unwrap_or_default(),
        };
        let bar_ids = id_list(mb.text_of("Bars"));
        for (ti, track) in song.tracks.iter_mut().enumerate() {
            let kit = if track.percussion { kits.get(ti).map(Vec::as_slice) } else { None };
            let bar = bar_ids.get(ti).and_then(|id| bars.get(id)).map(|b| {
                read_bar(b, &voices, &beats, &notes, &rhythms, kit, &mut song.warnings)
            });
            track.bars.push(bar.unwrap_or_default());
        }
        song.master_bars.push(master);
    }
    Ok(song)
}

fn read_bar(
    b: &El,
    voices: &HashMap<&str, &El>,
    beats: &HashMap<&str, &El>,
    notes: &HashMap<&str, &El>,
    rhythms: &HashMap<&str, &El>,
    kit: Option<&[KitPiece]>,
    w: &mut Vec<String>,
) -> Bar {
    let mut bar = Bar::default();
    for vid in id_list(b.text_of("Voices")).into_iter().filter(|v| *v != "-1") {
        let Some(v) = voices.get(vid) else { continue };
        let mut voice = Voice::default();
        for bid in id_list(v.text_of("Beats")) {
            let Some(be) = beats.get(bid) else { continue };
            let Some(rh) = be.child("Rhythm").and_then(|r| r.attr("ref")).and_then(|r| rhythms.get(r)) else {
                w.push(format!("beat {bid} without rhythm; skipped"));
                continue;
            };
            let Some(value) = rh.text_of("NoteValue").and_then(note_value) else {
                w.push(format!("unknown note value in rhythm of beat {bid}"));
                continue;
            };
            let dots = rh.child("AugmentationDot").and_then(|d| d.attr("count")?.parse().ok()).unwrap_or(0);
            let tuplet = rh
                .child("PrimaryTuplet")
                .and_then(|t| Some((t.attr("num")?.parse().ok()?, t.attr("den")?.parse().ok()?)))
                .unwrap_or((1, 1));
            let ns = id_list(be.text_of("Notes")).into_iter().filter_map(|nid| notes.get(nid)).filter_map(|n| read_note(n, kit)).collect();
            voice.beats.push(Beat { duration: Duration { value, dots, tuplet }, notes: ns, grace: be.child("GraceNotes").is_some() });
        }
        bar.voices.push(voice);
    }
    bar
}

/// One drum of a GP7 kit: what it plays and where it sits on the staff.
#[derive(Debug, Clone, Copy)]
struct KitPiece {
    midi: u8,
    head: DrumHead,
}

/// A GP7 kit's articulations in file order: notes point at them by index (`<InstrumentArticulation>`).
fn kit(t: &El) -> Vec<KitPiece> {
    let mut out = Vec::new();
    let Some(elements) = t.path(&["InstrumentSet", "Elements"]) else { return out };
    for e in elements.children("Element") {
        let Some(arts) = e.child("Articulations") else { continue };
        for a in arts.children("Articulation") {
            let midi = a.text_of("OutputMidiNumber").and_then(|x| x.trim().parse().ok()).unwrap_or(0);
            let staff_line = a.text_of("StaffLine").and_then(|x| x.trim().parse().ok()).unwrap_or(4);
            let head = a.text_of("Noteheads").and_then(|x| x.split_whitespace().next()).unwrap_or("");
            out.push(KitPiece { midi, head: DrumHead { staff_line, cross: head.contains('X') } });
        }
    }
    out
}

fn read_note(n: &El, kit: Option<&[KitPiece]>) -> Option<Note> {
    if let Some(kit) = kit {
        // A drum hit: the kit says which drum and where it is drawn. GP6 kits (Element/Variation) are
        // not mapped yet; their hits are skipped rather than played as the wrong drum.
        let i: usize = n.text_of("InstrumentArticulation")?.trim().parse().ok()?;
        let piece = kit.get(i).filter(|p| p.midi > 0)?;
        return Some(Note {
            midi: Some(piece.midi),
            drum: Some(piece.head),
            tie_destination: n.child("Tie").and_then(|t| t.attr("destination")) == Some("true"),
            effects: NoteEffects { accent: n.child("Accent").is_some(), ..Default::default() },
            ..Default::default()
        });
    }
    let string: u8 = prop_num(n, "String", "String")?;
    let fret: u8 = prop_num(n, "Fret", "Fret")?;
    let f = |name: &str| prop_num::<f32>(n, name, "Float");
    let bend = prop_flag(n, "Bended").then(|| Bend {
        // GPIF bend values: 100 = one whole tone.
        origin: f("BendOriginValue").unwrap_or(0.0) / 50.0,
        middle: f("BendMiddleValue").or(f("BendDestinationValue")).unwrap_or(0.0) / 50.0,
        destination: f("BendDestinationValue").unwrap_or(0.0) / 50.0,
    });
    Some(Note {
        string,
        fret,
        midi: prop_num(n, "Midi", "Number"),
        drum: None,
        tie_destination: n.child("Tie").and_then(|t| t.attr("destination")) == Some("true"),
        effects: NoteEffects {
            hammer_origin: prop_flag(n, "HopoOrigin"),
            hammer_destination: prop_flag(n, "HopoDestination"),
            slide: prop_num(n, "Slide", "Flags").unwrap_or(0),
            bend,
            palm_mute: prop_flag(n, "PalmMuted"),
            dead: prop_flag(n, "Muted"),
            let_ring: n.child("LetRing").is_some(),
            vibrato: n.child("Vibrato").is_some(),
            harmonic: prop(n, "HarmonicType").is_some(),
            tapped: prop_flag(n, "Tapped") || prop_flag(n, "LeftHandTapped"),
            accent: n.child("Accent").is_some(),
        },
    })
}
