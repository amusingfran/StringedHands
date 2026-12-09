//! Song track → systems of primitives. One spacing engine for every view: each onset in a bar is a
//! column shared by all staves, so a future standard staff lines up note for note with the tab.

use gp_format::{Beat, Jump, NoteValue, Song, Target, TPQ};

use crate::display::*;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum View { Tab, TabRhythm }

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode { Page, Line }

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Options {
    pub view: View,
    pub mode: Mode,
    /// Available width in points (page mode).
    pub width: f32,
    /// 0.75–2.0.
    pub zoom: f32,
}

/// DESIGN.md geometry at zoom 1, scaled.
struct M {
    z: f32,
    gap: f32,
    fret: f32,
    small: f32,
    margin_l: f32,
    margin_r: f32,
    lane: f32,
    rhythm: f32,
    sys_gap: f32,
    note_dx: f32,
    quarter: f32,
    min_col: f32,
    pad_l: f32,
    pad_r: f32,
}

impl M {
    fn new(z: f32) -> M {
        M {
            z,
            gap: 11.0 * z,
            fret: 13.5 * z,
            small: 11.5 * z,
            margin_l: 34.0 * z,
            margin_r: 12.0 * z,
            lane: 30.0 * z,
            rhythm: 32.0 * z,
            sys_gap: 48.0 * z,
            note_dx: 9.0 * z,
            quarter: 30.0 * z,
            min_col: 17.0 * z,
            pad_l: 8.0 * z,
            pad_r: 4.0 * z,
        }
    }
}

struct BarPlan {
    /// (tick, ticks until next onset)
    cols: Vec<(u32, u32)>,
    natural: Vec<f32>,
    fixed: f32,
    ticks: u32,
}

fn fret_text(n: &gp_format::Note) -> String {
    let f = &n.effects;
    if f.dead {
        "✕".into()
    } else if f.harmonic {
        format!("<{}>", n.fret)
    } else if n.tie_destination {
        format!("({})", n.fret)
    } else {
        n.fret.to_string()
    }
}

fn plan_bar(song: &Song, track: usize, bar: usize, m: &M) -> BarPlan {
    let ticks = song.master_bars[bar].ticks();
    let b = &song.tracks[track].bars[bar];
    let mut onsets: Vec<(u32, usize)> = Vec::new(); // (tick, widest text chars)
    for v in &b.voices {
        let mut t = 0;
        for beat in v.beats.iter().filter(|b| !b.grace) {
            let chars = beat.notes.iter().map(|n| fret_text(n).chars().count()).max().unwrap_or(1);
            onsets.push((t.min(ticks), chars));
            t += beat.duration.ticks();
        }
    }
    onsets.sort();
    let mut cols: Vec<(u32, u32, usize)> = Vec::new();
    for (t, c) in onsets {
        match cols.last_mut() {
            Some(last) if last.0 == t => last.2 = last.2.max(c),
            _ => cols.push((t, 0, c)),
        }
    }
    cols.retain(|c| c.0 < ticks.max(1));
    if cols.is_empty() {
        cols.push((0, ticks, 1));
    }
    for i in 0..cols.len() {
        let next = cols.get(i + 1).map_or(ticks, |c| c.0);
        cols[i].1 = next.saturating_sub(cols[i].0).max(1);
    }
    let natural = cols
        .iter()
        .map(|&(_, d, chars)| {
            let prop = m.quarter * (d as f32 / TPQ as f32).powf(0.6);
            let text = chars as f32 * m.fret * 0.62 + 6.0 * m.z;
            prop.max(m.min_col).max(text)
        })
        .collect();
    let mb = &song.master_bars[bar];
    let fixed = m.pad_l + m.pad_r + if mb.repeat_start { 8.0 * m.z } else { 0.0 } + if mb.repeat_end.is_some() { 8.0 * m.z } else { 0.0 };
    BarPlan { cols: cols.iter().map(|c| (c.0, c.1)).collect(), natural, fixed, ticks }
}

fn beams(v: NoteValue) -> u32 {
    match v {
        NoteValue::Eighth => 1,
        NoteValue::N16 => 2,
        NoteValue::N32 => 3,
        NoteValue::N64 => 4,
        NoteValue::N128 => 5,
        _ => 0,
    }
}

fn rest_glyph(v: NoteValue) -> (u32, u32) {
    match v {
        NoteValue::Whole => (0xE4E3, 0x1D13B),
        NoteValue::Half => (0xE4E4, 0x1D13C),
        NoteValue::Quarter => (0xE4E5, 0x1D13D),
        NoteValue::Eighth => (0xE4E6, 0x1D13E),
        NoteValue::N16 => (0xE4E7, 0x1D13F),
        NoteValue::N32 => (0xE4E8, 0x1D140),
        _ => (0xE4E9, 0x1D141),
    }
}

fn bend_label(semis: f32) -> String {
    let q = (semis * 2.0).round() as i32; // half steps of a semitone pair: 1 = 1/2 tone
    match q {
        ..=0 => String::new(),
        1 => "1/4".into(),
        2 => "1/2".into(),
        4 => "full".into(),
        n if n % 4 == 0 => format!("{}", n / 4),
        n if n % 4 == 2 => format!("{} 1/2", n / 4),
        n => format!("{:.1}", n as f32 / 4.0),
    }
}

fn jump_text(j: Jump) -> &'static str {
    use Jump::*;
    match j {
        DaCapo => "D.C.", DaCapoAlCoda => "D.C. al Coda", DaCapoAlDoubleCoda => "D.C. al Doble Coda",
        DaCapoAlFine => "D.C. al Fine", DaSegno => "D.S.", DaSegnoAlCoda => "D.S. al Coda",
        DaSegnoAlDoubleCoda => "D.S. al Doble Coda", DaSegnoAlFine => "D.S. al Fine", DaSegnoSegno => "D.S.S.",
        DaSegnoSegnoAlCoda => "D.S.S. al Coda", DaSegnoSegnoAlDoubleCoda => "D.S.S. al Doble Coda",
        DaSegnoSegnoAlFine => "D.S.S. al Fine", DaCoda => "To Coda", DaDoubleCoda => "To Doble Coda",
    }
}

/// Last drawn note on a string of a voice: for ligados and slides into the next one.
#[derive(Clone, Copy)]
struct Prev { system: usize, x: f32, fret: u8, hammer: bool, slide: u8 }

pub fn layout(song: &Song, track: usize, o: &Options) -> Layout {
    let m = M::new(o.zoom.clamp(0.5, 3.0));
    let t = &song.tracks[track];
    let n_str = t.tuning.len().max(1);
    let staff_h = (n_str - 1) as f32 * m.gap;
    let plans: Vec<BarPlan> = (0..song.master_bars.len()).map(|b| plan_bar(song, track, b, &m)).collect();
    let bar_nat = |p: &BarPlan| p.fixed + p.natural.iter().sum::<f32>();

    // Break into systems.
    let avail = (o.width - m.margin_l - m.margin_r).max(120.0 * m.z);
    let mut ranges: Vec<(usize, usize)> = Vec::new();
    match o.mode {
        Mode::Line => ranges.push((0, plans.len())),
        Mode::Page => {
            let mut start = 0;
            let mut used = 0.0;
            for (i, p) in plans.iter().enumerate() {
                let w = bar_nat(p);
                if i > start && used + w > avail {
                    ranges.push((start, i));
                    start = i;
                    used = 0.0;
                }
                used += w;
            }
            if start < plans.len() {
                ranges.push((start, plans.len()));
            }
        }
    }

    let mut systems = Vec::new();
    let mut columns = Vec::new();
    let mut bars = vec![BarSlot { system: 0, x: 0.0, width: 0.0 }; plans.len()];
    let mut y = 12.0 * m.z;
    let mut doc_w: f32 = o.width;
    let mut prev: Vec<Vec<Option<Prev>>> = vec![vec![None; n_str]; 4];
    let mut runs: Vec<[Option<(usize, f32, f32)>; 2]> = vec![[None, None]; 4]; // per voice: palm mute, let ring

    for (si, &(b0, b1)) in ranges.iter().enumerate() {
        let natural: f32 = plans[b0..b1].iter().map(bar_nat).sum();
        let fixed: f32 = plans[b0..b1].iter().map(|p| p.fixed).sum();
        let last = si + 1 == ranges.len();
        let stretch = match o.mode {
            Mode::Page if !(last && natural < 0.75 * avail) => ((avail - fixed) / (natural - fixed).max(1.0)).max(1.0),
            _ => 1.0,
        };
        let sys_w = if stretch > 1.0 { avail } else { natural };
        let x0 = m.margin_l;
        let top = y;
        let row_a = top + 8.0 * m.z;
        let row_b = top + 21.0 * m.z;
        let st = top + m.lane;
        let sb = st + staff_h;
        let ys = |s: usize| st + (n_str - 1 - s) as f32 * m.gap;
        let rhythm = o.view == View::TabRhythm;
        let bottom = if rhythm { sb + m.rhythm } else { sb + 6.0 * m.z };
        let mut p: Vec<Prim> = Vec::new();

        // Strings and tuning.
        for s in 0..n_str {
            p.push(Prim::Line { x1: x0, y1: ys(s), x2: x0 + sys_w, y2: ys(s), width: 1.0, role: Role::Staff, dashed: false });
            if let Some(&pitch) = t.tuning.get(s) {
                const N: [&str; 12] = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"];
                p.push(Prim::Text { x: x0 - 6.0 * m.z, y: ys(s), text: N[pitch as usize % 12].into(), size: m.small, bold: false, anchor: Anchor::Right, role: Role::Muted, knockout: false });
            }
        }
        p.push(Prim::Text { x: x0, y: row_a, text: format!("{}", b0 + 1), size: m.small, bold: false, anchor: Anchor::Left, role: Role::Muted, knockout: false });

        let mut x = x0;
        for b in b0..b1 {
            let plan = &plans[b];
            let mb = &song.master_bars[b];
            let bw = plan.fixed + plan.natural.iter().map(|w| w * stretch).sum::<f32>();
            bars[b] = BarSlot { system: si, x, width: bw };
            // Bar line at the start (thin), repeat signs.
            let mid = st + staff_h / 2.0;
            let dots = |p: &mut Vec<Prim>, dx: f32| {
                for dy in [-m.gap * 0.5, m.gap * 0.5] {
                    p.push(Prim::Circle { x: dx, y: mid + dy, r: 1.6 * m.z, role: Role::Ink });
                }
            };
            if mb.repeat_start {
                p.push(Prim::Line { x1: x + 1.25, y1: st, x2: x + 1.25, y2: sb, width: 2.5, role: Role::Ink, dashed: false });
                p.push(Prim::Line { x1: x + 4.5 * m.z, y1: st, x2: x + 4.5 * m.z, y2: sb, width: 1.0, role: Role::Ink, dashed: false });
                dots(&mut p, x + 8.0 * m.z);
            } else {
                p.push(Prim::Line { x1: x, y1: st, x2: x, y2: sb, width: 1.25, role: Role::Staff, dashed: false });
            }
            let end = x + bw;
            if let Some(count) = mb.repeat_end {
                dots(&mut p, end - 8.0 * m.z);
                p.push(Prim::Line { x1: end - 4.5 * m.z, y1: st, x2: end - 4.5 * m.z, y2: sb, width: 1.0, role: Role::Ink, dashed: false });
                p.push(Prim::Line { x1: end - 1.25, y1: st, x2: end - 1.25, y2: sb, width: 2.5, role: Role::Ink, dashed: false });
                if count > 2 {
                    p.push(Prim::Text { x: end, y: row_a, text: format!("×{count}"), size: m.small, bold: true, anchor: Anchor::Right, role: Role::Ink, knockout: false });
                }
            }
            if b + 1 == plans.len() {
                p.push(Prim::Line { x1: end - 5.0 * m.z, y1: st, x2: end - 5.0 * m.z, y2: sb, width: 1.0, role: Role::Ink, dashed: false });
                p.push(Prim::Line { x1: end - 1.25, y1: st, x2: end - 1.25, y2: sb, width: 2.5, role: Role::Ink, dashed: false });
            }
            // Text above: section, endings, navigation.
            let mut label_x = x + if b == b0 { 22.0 * m.z } else { 3.0 * m.z };
            if let Some(sec) = &mb.section {
                p.push(Prim::Text { x: label_x, y: row_a, text: sec.clone(), size: m.small, bold: true, anchor: Anchor::Left, role: Role::Ink, knockout: false });
                label_x += (sec.chars().count() as f32 * 0.6 + 1.5) * m.small;
            }
            if !mb.alt_endings.is_empty() {
                let ey = row_a + 5.0 * m.z;
                p.push(Prim::Line { x1: x + 2.0, y1: ey, x2: end - 2.0, y2: ey, width: 1.0, role: Role::Ink, dashed: false });
                p.push(Prim::Line { x1: x + 2.0, y1: ey, x2: x + 2.0, y2: ey + 6.0 * m.z, width: 1.0, role: Role::Ink, dashed: false });
                let txt = mb.alt_endings.iter().map(|e| e.to_string()).collect::<Vec<_>>().join(", ") + ".";
                p.push(Prim::Text { x: label_x, y: row_a - 1.0 * m.z, text: txt, size: m.small, bold: false, anchor: Anchor::Left, role: Role::Ink, knockout: false });
            }
            for tg in &mb.targets {
                let (g, f) = match tg {
                    Target::Segno | Target::SegnoSegno => (0xE047, 0x1D10B),
                    Target::Coda | Target::DoubleCoda => (0xE048, 0x1D10C),
                    Target::Fine => (0, 0),
                };
                if g == 0 {
                    p.push(Prim::Text { x: end - 2.0, y: row_a, text: "Fine".into(), size: m.small, bold: true, anchor: Anchor::Right, role: Role::Ink, knockout: false });
                } else {
                    p.push(Prim::Glyph { x: x + 6.0 * m.z, y: row_a, smufl: g, fallback: f, size: 20.0 * m.z, role: Role::Ink });
                }
            }
            if let Some(j) = mb.jumps.first() {
                p.push(Prim::Text { x: end - 2.0, y: row_a, text: jump_text(*j).into(), size: m.small, bold: true, anchor: Anchor::Right, role: Role::Ink, knockout: false });
            }

            // Columns.
            let mut cx = x + m.pad_l + if mb.repeat_start { 8.0 * m.z } else { 0.0 };
            let col_start = columns.len();
            for (ci, &(tick, d)) in plan.cols.iter().enumerate() {
                let w = plan.natural[ci] * stretch;
                columns.push(Column { bar: b, tick, ticks: d, system: si, x: cx, width: w });
                cx += w;
            }
            let cols = &columns[col_start..];
            let col_x = |tick: u32| -> f32 {
                let i = cols.partition_point(|c| c.tick <= tick).saturating_sub(1);
                cols[i].x + m.note_dx
            };

            // Notes, voice by voice.
            for (vi, v) in t.bars[b].voices.iter().enumerate().take(4) {
                let mut tick = 0u32;
                let mut group: Vec<(f32, u32, &Beat)> = Vec::new(); // rhythm beaming: (x, tick, beat)
                let group_len = if mb.time_sig.1 == 8 && mb.time_sig.0 % 3 == 0 { TPQ * 3 / 2 } else { TPQ };
                let flush = |p: &mut Vec<Prim>, group: &mut Vec<(f32, u32, &Beat)>| {
                    if !rhythm || group.is_empty() {
                        group.clear();
                        return;
                    }
                    let yb = sb + 21.0 * m.z;
                    let (bh, bg) = (3.5 * m.z, 2.5 * m.z);
                    if group.len() == 1 {
                        let (gx, _, beat) = group[0];
                        for k in 0..beams(beat.duration.value) {
                            let fy = yb - k as f32 * 5.0 * m.z;
                            p.push(Prim::Curve { x1: gx, y1: fy, cx1: gx + 2.0 * m.z, cy1: fy - 2.0 * m.z, cx2: gx + 7.0 * m.z, cy2: fy - 4.0 * m.z, x2: gx + 6.0 * m.z, y2: fy - 9.0 * m.z, width: 1.6 * m.z, role: Role::Ink });
                        }
                    } else {
                        let max_level = group.iter().map(|(_, _, b)| beams(b.duration.value)).max().unwrap_or(0);
                        for k in 1..=max_level {
                            let by = yb - bh - (k - 1) as f32 * (bh + bg);
                            for i in 0..group.len() {
                                let (gx, _, beat) = group[i];
                                if beams(beat.duration.value) < k {
                                    continue;
                                }
                                let next_has = group.get(i + 1).is_some_and(|(_, _, b)| beams(b.duration.value) >= k);
                                let prev_has = i > 0 && beams(group[i - 1].2.duration.value) >= k;
                                if next_has {
                                    let nx = group[i + 1].0;
                                    p.push(Prim::Rect { x: gx - 0.6, y: by, w: nx - gx + 1.2, h: bh, role: Role::Ink });
                                } else if !prev_has {
                                    // Lone sub-beam: a stub toward a neighbour.
                                    let stub = 6.0 * m.z;
                                    let sx = if i + 1 < group.len() { gx } else { gx - stub };
                                    p.push(Prim::Rect { x: sx - 0.6, y: by, w: stub + 1.2, h: bh, role: Role::Ink });
                                }
                            }
                        }
                    }
                    group.clear();
                };
                let mut tuplet_run: Vec<f32> = Vec::new();
                let mut tuplet_kind = (1u8, 1u8);
                for beat in v.beats.iter() {
                    if beat.grace {
                        continue;
                    }
                    let d = beat.duration.ticks();
                    let nx = col_x(tick.min(plan.ticks.saturating_sub(1)));
                    // Rhythm strip.
                    if rhythm && vi == 0 {
                        let val = beat.duration.value;
                        let (stem_top, stem_bot) = (sb + 4.0 * m.z, sb + 21.0 * m.z);
                        if beat.notes.is_empty() {
                            flush(&mut p, &mut group);
                            let (g, f) = rest_glyph(val);
                            p.push(Prim::Glyph { x: nx, y: sb + 13.0 * m.z, smufl: g, fallback: f, size: 18.0 * m.z, role: Role::Ink });
                        } else {
                            if val != NoteValue::Whole {
                                p.push(Prim::Line { x1: nx, y1: stem_top, x2: nx, y2: stem_bot, width: 1.25 * m.z, role: Role::Ink, dashed: false });
                            }
                            if beams(val) > 0 {
                                if group.first().is_some_and(|&(_, g0, _)| g0 / group_len != tick / group_len) {
                                    flush(&mut p, &mut group);
                                }
                                group.push((nx, tick, beat));
                            } else {
                                flush(&mut p, &mut group);
                            }
                        }
                        for k in 0..beat.duration.dots {
                            p.push(Prim::Circle { x: nx + (4.5 + 3.5 * k as f32) * m.z, y: stem_bot - 1.5 * m.z, r: 1.3 * m.z, role: Role::Ink });
                        }
                        // Tuplet numbers, centred under each complete run.
                        let tk = beat.duration.tuplet;
                        if tk != tuplet_kind || tuplet_run.len() as u8 >= tuplet_kind.0.max(1) {
                            if tuplet_kind.0 > 1 && !tuplet_run.is_empty() {
                                let cxm = (tuplet_run[0] + tuplet_run[tuplet_run.len() - 1]) / 2.0;
                                p.push(Prim::Text { x: cxm, y: sb + 27.0 * m.z, text: tuplet_kind.0.to_string(), size: m.small, bold: false, anchor: Anchor::Center, role: Role::Ink, knockout: false });
                            }
                            tuplet_run.clear();
                            tuplet_kind = tk;
                        }
                        tuplet_run.push(nx);
                    }
                    // Effects lane runs (palm mute, let ring).
                    for (ri, on) in [beat.notes.iter().any(|n| n.effects.palm_mute), beat.notes.iter().any(|n| n.effects.let_ring)].into_iter().enumerate() {
                        let slot = &mut runs[vi][ri];
                        match (on, *slot) {
                            (true, Some((s, a, _))) if s == si => *slot = Some((s, a, nx)),
                            (true, _) => {
                                if let Some(r) = slot.take() { push_run(&mut systems, &mut p, si, r, ri, row_b, &m); }
                                *slot = Some((si, nx, nx));
                            }
                            (false, Some(r)) => {
                                push_run(&mut systems, &mut p, si, r, ri, row_b, &m);
                                *slot = None;
                            }
                            _ => {}
                        }
                    }
                    for n in &beat.notes {
                        let s = (n.string as usize).min(n_str - 1);
                        let yy = ys(s);
                        let txt = fret_text(n);
                        let tw = txt.chars().count() as f32 * m.fret * 0.31;
                        p.push(Prim::Text { x: nx, y: yy, text: txt, size: m.fret, bold: true, anchor: Anchor::Center, role: Role::Ink, knockout: true });
                        let fx = &n.effects;
                        // Ligado or slide from the previous note on this string.
                        if let Some(pv) = prev[vi][s] {
                            let (x1, x2) = if pv.system == si { (pv.x + 5.0 * m.z, nx - 5.0 * m.z) } else { (x0 + 2.0, nx - 5.0 * m.z) };
                            if (pv.hammer || fx.hammer_destination) && x2 > x1 {
                                let cy = yy - 10.0 * m.z;
                                p.push(Prim::Curve { x1, y1: yy - 6.0 * m.z, cx1: x1 + (x2 - x1) * 0.25, cy1: cy, cx2: x1 + (x2 - x1) * 0.75, cy2: cy, x2, y2: yy - 6.0 * m.z, width: 1.5 * m.z, role: Role::Ink });
                            }
                            if pv.slide & 3 != 0 && x2 > x1 {
                                let up = n.fret >= pv.fret;
                                let d = 3.5 * m.z;
                                p.push(Prim::Line { x1: x1 + 2.0 * m.z, y1: if up { yy + d } else { yy - d }, x2: x2 - 2.0 * m.z, y2: if up { yy - d } else { yy + d }, width: 1.25 * m.z, role: Role::Ink, dashed: false });
                            }
                        }
                        let d = 3.5 * m.z;
                        if fx.slide & 4 != 0 || fx.slide & 8 != 0 {
                            let up = fx.slide & 8 != 0;
                            p.push(Prim::Line { x1: nx + tw + 3.0 * m.z, y1: if up { yy + d } else { yy - d }, x2: nx + tw + 12.0 * m.z, y2: if up { yy - d } else { yy + d }, width: 1.25 * m.z, role: Role::Ink, dashed: false });
                        }
                        if fx.slide & 16 != 0 || fx.slide & 32 != 0 {
                            let from_below = fx.slide & 16 != 0;
                            p.push(Prim::Line { x1: nx - tw - 12.0 * m.z, y1: if from_below { yy + d } else { yy - d }, x2: nx - tw - 3.0 * m.z, y2: if from_below { yy - d } else { yy + d }, width: 1.25 * m.z, role: Role::Ink, dashed: false });
                        }
                        if let Some(bend) = fx.bend {
                            let peak = bend.middle.max(bend.destination);
                            let (bx, by) = (nx + tw + 2.0 * m.z, yy);
                            let (tx, ty) = (bx + 9.0 * m.z, row_b + 6.0 * m.z);
                            p.push(Prim::Curve { x1: bx, y1: by, cx1: tx, cy1: by, cx2: tx, cy2: by, x2: tx, y2: ty, width: 1.5 * m.z, role: Role::Ink });
                            p.push(Prim::Line { x1: tx - 2.5 * m.z, y1: ty + 3.5 * m.z, x2: tx, y2: ty, width: 1.5 * m.z, role: Role::Ink, dashed: false });
                            p.push(Prim::Line { x1: tx + 2.5 * m.z, y1: ty + 3.5 * m.z, x2: tx, y2: ty, width: 1.5 * m.z, role: Role::Ink, dashed: false });
                            p.push(Prim::Text { x: tx, y: row_b - 1.0 * m.z, text: bend_label(peak), size: m.small, bold: false, anchor: Anchor::Center, role: Role::Ink, knockout: false });
                            if bend.destination + 0.1 < bend.middle {
                                let rx = tx + 9.0 * m.z;
                                p.push(Prim::Curve { x1: tx, y1: ty, cx1: rx, cy1: ty, cx2: rx, cy2: ty, x2: rx, y2: by - 7.0 * m.z, width: 1.5 * m.z, role: Role::Ink });
                            }
                        }
                        if fx.vibrato {
                            p.push(Prim::Text { x: nx + 4.0 * m.z, y: row_b, text: "∿∿".into(), size: m.small, bold: false, anchor: Anchor::Left, role: Role::Ink, knockout: false });
                        }
                        if fx.tapped {
                            p.push(Prim::Text { x: nx, y: row_b, text: "T".into(), size: m.small, bold: true, anchor: Anchor::Center, role: Role::Ink, knockout: false });
                        }
                        prev[vi][s] = Some(Prev { system: si, x: nx, fret: n.fret, hammer: fx.hammer_origin, slide: fx.slide });
                    }
                    tick += d;
                }
                flush(&mut p, &mut group);
                if rhythm && vi == 0 && tuplet_kind.0 > 1 && !tuplet_run.is_empty() {
                    let cxm = (tuplet_run[0] + tuplet_run[tuplet_run.len() - 1]) / 2.0;
                    p.push(Prim::Text { x: cxm, y: sb + 27.0 * m.z, text: tuplet_kind.0.to_string(), size: m.small, bold: false, anchor: Anchor::Center, role: Role::Ink, knockout: false });
                }
            }
            x = end;
        }
        // Close effect runs at the system end.
        for v in runs.iter_mut() {
            for (ri, slot) in v.iter_mut().enumerate() {
                if let Some(r) = slot.take() {
                    push_run(&mut systems, &mut p, si, r, ri, row_b, &m);
                }
            }
        }
        // Right border.
        if b1 < plans.len() {
            p.push(Prim::Line { x1: x0 + sys_w, y1: st, x2: x0 + sys_w, y2: sb, width: 1.25, role: Role::Staff, dashed: false });
        }
        doc_w = doc_w.max(x0 + sys_w + m.margin_r);
        systems.push(System { x: x0, width: sys_w, top, bottom, staff_top: st, staff_bottom: if rhythm { sb + 22.0 * m.z } else { sb }, first_bar: b0, end_bar: b1, prims: p });
        y = bottom + m.sys_gap;
    }
    Layout { systems, columns, bars, width: doc_w, height: y - m.sys_gap + 12.0 * m.z, note_dx: m.note_dx }
}

fn push_run(_systems: &mut [System], p: &mut Vec<Prim>, _si: usize, run: (usize, f32, f32), kind: usize, row: f32, m: &M) {
    let (_, a, b) = run;
    let label = if kind == 0 { "P.M." } else { "let ring" };
    p.push(Prim::Text { x: a - 4.0 * m.z, y: row, text: label.into(), size: m.small, bold: false, anchor: Anchor::Left, role: Role::Ink, knockout: false });
    let lx = a - 4.0 * m.z + (label.len() as f32 * 0.55 + 0.4) * m.small;
    if b > lx + 4.0 * m.z {
        p.push(Prim::Line { x1: lx, y1: row, x2: b + 4.0 * m.z, y2: row, width: 1.0, role: Role::Ink, dashed: true });
        p.push(Prim::Line { x1: b + 4.0 * m.z, y1: row - 3.0 * m.z, x2: b + 4.0 * m.z, y2: row + 3.0 * m.z, width: 1.0, role: Role::Ink, dashed: false });
    }
}
