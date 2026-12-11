//! Standard notation on a five-line staff, for drum kits and for tracks that are read from a score
//! rather than a tab (keys, voice, winds, strings). Heads, stems, beams, flags, rests, dots,
//! accidentals, ties and ledger lines; the clef and key signature at the start of each system.

use gp_format::{Beat, NoteValue};

use crate::display::*;

/// What a five-line staff shows.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Clef { Treble, Bass, Percussion }

impl Clef {
    /// Diatonic step of the bottom line (C4 = 4·7).
    fn bottom(self) -> i32 {
        match self {
            Clef::Treble => 4 * 7 + 2, // E4
            Clef::Bass => 2 * 7 + 4,   // G2
            Clef::Percussion => 0,
        }
    }
}

pub(crate) struct Ctx {
    pub clef: Clef,
    /// Top and bottom line.
    pub st: f32,
    pub sb: f32,
    pub gap: f32,
    pub z: f32,
    pub key: i8,
    /// Heads take the track colour in a multitrack score.
    pub head_role: Role,
    /// Ticks per beaming group.
    pub group_len: u32,
    pub system: usize,
    /// Where a tie that comes from the previous system starts.
    pub x_start: f32,
}

/// The last head of each pitch, for ties: (system, x).
pub(crate) type Ties = Vec<Option<(usize, f32)>>;

pub(crate) fn new_ties() -> Ties { vec![None; 128] }

const SHARP_ORDER: [usize; 7] = [3, 0, 4, 1, 5, 2, 6]; // F C G D A E B
const FLAT_ORDER: [usize; 7] = [6, 2, 5, 1, 4, 0, 3]; // B E A D G C F

/// A glyph whose SMuFL baseline sits at `baseline`. The canvas centres glyphs on the cap height,
/// 0.71 em, so the baseline lies 0.355 em below the `y` it is given.
pub(crate) fn smufl(p: &mut Vec<Prim>, x: f32, baseline: f32, code: u32, fallback: u32, size: f32, role: Role) {
    p.push(Prim::Glyph { x, y: baseline - 0.355 * size, smufl: code, fallback, size, role });
}

/// Width of the clef and key signature before the first bar of a system.
pub(crate) fn lead(gap: f32, max_key: i8) -> f32 {
    gap * (3.2 + max_key.unsigned_abs() as f32 * 1.0 + 0.8)
}

/// Clef and key signature at the start of a system.
pub(crate) fn draw_start(p: &mut Vec<Prim>, x0: f32, c: &Ctx) {
    let size = 4.0 * c.gap;
    let half = c.gap / 2.0;
    let mid = (c.st + c.sb) / 2.0;
    match c.clef {
        Clef::Treble => smufl(p, x0 + 1.5 * c.gap, c.sb - c.gap, 0xE050, 0x1D11E, size, Role::Ink),
        Clef::Bass => smufl(p, x0 + 1.5 * c.gap, c.sb - 3.0 * c.gap, 0xE062, 0x1D122, size, Role::Ink),
        Clef::Percussion => {
            smufl(p, x0 + 1.4 * c.gap, mid, 0xE069, 0x1D125, size, Role::Ink);
            return;
        }
    }
    // Positions above the bottom line (treble); the bass clef sits a third lower.
    let shift = if c.clef == Clef::Bass { -2 } else { 0 };
    let (positions, code, fb): ([i32; 7], u32, u32) = if c.key >= 0 {
        ([8, 5, 9, 6, 3, 7, 4], 0xE262, 0x266F)
    } else {
        ([4, 7, 3, 6, 2, 5, 1], 0xE260, 0x266D)
    };
    for i in 0..(c.key.unsigned_abs() as usize).min(7) {
        let y = c.sb - (positions[i] + shift) as f32 * half;
        smufl(p, x0 + (3.4 + i as f32) * c.gap, y, code, fb, size, Role::Ink);
    }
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

fn rest_code(v: NoteValue) -> (u32, u32) {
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

struct Head {
    /// Staff position: 0 = bottom line, 8 = top line, odd = spaces.
    pos: i32,
    cross: bool,
    /// Accidental to print: −1 flat, 0 natural, 1 sharp.
    acc: Option<i8>,
    midi: Option<u8>,
    tie: bool,
}

struct Event<'a> {
    x: f32,
    tick: u32,
    beat: &'a Beat,
    heads: Vec<Head>,
}

/// A sounding pitch spelled in the key: (diatonic step, alteration).
fn spell(midi: u8, key: i8) -> (i32, i8) {
    const SHARPS: [(i32, i8); 12] = [(0, 0), (0, 1), (1, 0), (1, 1), (2, 0), (3, 0), (3, 1), (4, 0), (4, 1), (5, 0), (5, 1), (6, 0)];
    const FLATS: [(i32, i8); 12] = [(0, 0), (1, -1), (1, 0), (2, -1), (2, 0), (3, 0), (4, -1), (4, 0), (5, -1), (5, 0), (6, -1), (6, 0)];
    let (letter, alter) = if key >= 0 { SHARPS[midi as usize % 12] } else { FLATS[midi as usize % 12] };
    let octave = midi as i32 / 12 - 1;
    (octave * 7 + letter, alter)
}

/// The key's alteration of each letter (C … B).
fn key_alters(key: i8) -> [i8; 7] {
    let mut a = [0i8; 7];
    let n = (key.unsigned_abs() as usize).min(7);
    for i in 0..n {
        if key > 0 { a[SHARP_ORDER[i]] = 1 } else { a[FLAT_ORDER[i]] = -1 }
    }
    a
}

/// One voice of one bar. `items`: (x of the column, tick in the bar, beat).
pub(crate) fn engrave_voice(p: &mut Vec<Prim>, items: &[(f32, u32, &Beat)], voice: usize, c: &Ctx, pitch: &dyn Fn(&gp_format::Note) -> Option<u8>, ties: &mut Ties) {
    let half = c.gap / 2.0;
    let z = c.z;
    let ypos = |pos: i32| c.sb - pos as f32 * half;
    let alters = key_alters(c.key);
    // Accidentals in force in this bar, by diatonic step.
    let mut state: std::collections::HashMap<i32, i8> = std::collections::HashMap::new();

    let mut events: Vec<Event> = Vec::with_capacity(items.len());
    for &(x, tick, beat) in items {
        let mut heads = Vec::new();
        for n in &beat.notes {
            if c.clef == Clef::Percussion {
                if let Some(h) = n.drum {
                    heads.push(Head { pos: 8 - h.staff_line as i32, cross: h.cross, acc: None, midi: None, tie: false });
                }
                continue;
            }
            let Some(m) = pitch(n) else { continue };
            let (step, alter) = spell(m, c.key);
            let current = *state.get(&step).unwrap_or(&alters[step.rem_euclid(7) as usize]);
            let acc = if alter != current && !n.tie_destination { Some(alter) } else { None };
            state.insert(step, alter);
            heads.push(Head { pos: step - c.clef.bottom(), cross: false, acc, midi: Some(m), tie: n.tie_destination });
        }
        heads.sort_by_key(|h| h.pos);
        events.push(Event { x, tick, beat, heads });
    }

    // Stem direction: drums up (a second voice down); pitched notes away from the middle line.
    let fixed_dir = if c.clef == Clef::Percussion || voice > 0 { Some(voice == 0) } else { None };
    let up_for = |heads: &[&Head]| -> bool {
        if let Some(d) = fixed_dir {
            return d;
        }
        let sum: i32 = heads.iter().map(|h| h.pos - 4).sum();
        sum < 0
    };

    // Beaming groups: consecutive beamable notes inside one beat group.
    let mut groups: Vec<Vec<usize>> = Vec::new();
    for (i, e) in events.iter().enumerate() {
        let beamable = !e.heads.is_empty() && beams(e.beat.duration.value) > 0;
        let joins = beamable
            && groups.last().is_some_and(|g| {
                let last = &events[*g.last().unwrap()];
                !last.heads.is_empty() && beams(last.beat.duration.value) > 0 && last.tick / c.group_len == e.tick / c.group_len && g.last() == Some(&(i - 1))
            });
        if joins {
            groups.last_mut().unwrap().push(i);
        } else {
            groups.push(vec![i]);
        }
    }

    let stem_len = 3.5 * c.gap;
    let head_w = |v: NoteValue| if v == NoteValue::Whole { c.gap * 1.6 } else { c.gap * 1.25 };
    let mut tuplet_marks: Vec<(f32, f32, u8)> = Vec::new(); // (x, y, number)

    for g in &groups {
        let first = &events[g[0]];
        if first.heads.is_empty() {
            // Rest.
            let v = first.beat.duration.value;
            let (code, fb) = rest_code(v);
            let base = if v == NoteValue::Whole { c.st + c.gap } else { (c.st + c.sb) / 2.0 };
            let off = if voice > 0 { 2.0 * c.gap } else { 0.0 };
            smufl(p, first.x, base + off, code, fb, 4.0 * c.gap, Role::Ink);
            for k in 0..first.beat.duration.dots {
                p.push(Prim::Circle { x: first.x + (8.0 + 3.5 * k as f32) * z, y: base + off - half, r: 1.3 * z, role: Role::Ink });
            }
            continue;
        }
        let all: Vec<&Head> = g.iter().flat_map(|&i| events[i].heads.iter()).collect();
        let up = up_for(&all);
        // Where the stems end: a flat beam over the group, or each note's own stem.
        let beam_y = if g.len() > 1 {
            Some(if up {
                g.iter().map(|&i| ypos(events[i].heads.last().unwrap().pos)).fold(f32::MAX, f32::min) - stem_len
            } else {
                g.iter().map(|&i| ypos(events[i].heads[0].pos)).fold(f32::MIN, f32::max) + stem_len
            })
        } else {
            None
        };
        let mut stems: Vec<(f32, f32)> = Vec::new(); // (stem x, stem end y)
        for &i in g {
            let e = &events[i];
            let v = e.beat.duration.value;
            let w = head_w(v);
            for h in &e.heads {
                let y = ypos(h.pos);
                // Ledger lines.
                let mut l = -2;
                while l >= h.pos {
                    p.push(Prim::Line { x1: e.x - w * 0.8, y1: ypos(l), x2: e.x + w * 0.8, y2: ypos(l), width: 1.0, role: Role::Staff, dashed: false });
                    l -= 2;
                }
                let mut l = 10;
                while l <= h.pos {
                    p.push(Prim::Line { x1: e.x - w * 0.8, y1: ypos(l), x2: e.x + w * 0.8, y2: ypos(l), width: 1.0, role: Role::Staff, dashed: false });
                    l += 2;
                }
                let open = matches!(v, NoteValue::Whole | NoteValue::Half);
                p.push(Prim::Notehead { x: e.x, y, w, cross: h.cross, open, role: c.head_role });
                if let Some(a) = h.acc {
                    let (code, fb) = match a { 1 => (0xE262, 0x266F), -1 => (0xE260, 0x266D), _ => (0xE261, 0x266E) };
                    smufl(p, e.x - w / 2.0 - 0.75 * c.gap, y, code, fb, 4.0 * c.gap, c.head_role);
                }
                for k in 0..e.beat.duration.dots {
                    let dy = if h.pos.rem_euclid(2) == 0 { -half } else { 0.0 };
                    p.push(Prim::Circle { x: e.x + w / 2.0 + (3.5 + 3.5 * k as f32) * z, y: y + dy, r: 1.4 * z, role: c.head_role });
                }
                // Tie from the previous head of the same pitch.
                if let Some(m) = h.midi {
                    if h.tie {
                        if let Some((sys, px)) = ties[m as usize] {
                            let x1 = if sys == c.system { px + w * 0.6 } else { (e.x - 2.4 * c.gap).max(c.x_start) };
                            let x2 = e.x - w * 0.6;
                            if x2 > x1 {
                                let dir = if up { 1.0 } else { -1.0 };
                                let (y1, cy) = (y + dir * half * 1.1, y + dir * (half * 1.1 + 4.0 * z));
                                p.push(Prim::Curve { x1, y1, cx1: x1 + (x2 - x1) * 0.25, cy1: cy, cx2: x1 + (x2 - x1) * 0.75, cy2: cy, x2, y2: y1, width: 1.4 * z, role: Role::Ink });
                            }
                        }
                    }
                    ties[m as usize] = Some((c.system, e.x));
                }
            }
            if v == NoteValue::Whole {
                continue;
            }
            let sx = if up { e.x + w / 2.0 - 0.6 * z } else { e.x - w / 2.0 + 0.6 * z };
            let (far, near) = if up {
                (ypos(e.heads[0].pos), ypos(e.heads.last().unwrap().pos))
            } else {
                (ypos(e.heads.last().unwrap().pos), ypos(e.heads[0].pos))
            };
            let end = beam_y.unwrap_or(if up { near - stem_len } else { near + stem_len });
            p.push(Prim::Line { x1: sx, y1: far, x2: sx, y2: end, width: 1.2 * z, role: Role::Ink, dashed: false });
            stems.push((sx, end));
            // Flags on a lone note.
            if beam_y.is_none() {
                for k in 0..beams(v) {
                    let dir = if up { 1.0 } else { -1.0 };
                    let fy = end + dir * k as f32 * 5.0 * z;
                    p.push(Prim::Curve { x1: sx, y1: fy, cx1: sx + 1.0 * z, cy1: fy + dir * 5.0 * z, cx2: sx + 8.5 * z, cy2: fy + dir * 6.0 * z, x2: sx + 6.5 * z, y2: fy + dir * 12.0 * z, width: 1.6 * z, role: Role::Ink });
                }
            }
        }
        // Beams.
        if let Some(by) = beam_y {
            let (bh, bg) = (0.5 * c.gap, 0.25 * c.gap);
            let levels: Vec<u32> = g.iter().map(|&i| beams(events[i].beat.duration.value)).collect();
            let max_level = levels.iter().copied().max().unwrap_or(0);
            for k in 1..=max_level {
                let off = (k - 1) as f32 * (bh + bg);
                let y = if up { by + off } else { by - off - bh };
                for i in 0..g.len() {
                    if levels[i] < k {
                        continue;
                    }
                    let next = i + 1 < g.len() && levels[i + 1] >= k;
                    let prev = i > 0 && levels[i - 1] >= k;
                    let x = stems[i].0;
                    if next {
                        let nx = stems[i + 1].0;
                        p.push(Prim::Rect { x: x - 0.6 * z, y, w: nx - x + 1.2 * z, h: bh, role: Role::Ink });
                    } else if !prev {
                        let stub = 0.9 * c.gap;
                        let sx = if i + 1 < g.len() { x } else { x - stub };
                        p.push(Prim::Rect { x: sx - 0.6 * z, y, w: stub + 1.2 * z, h: bh, role: Role::Ink });
                    }
                }
            }
        }
        // Tuplet number over (or under) a complete run.
        let tk = first.beat.duration.tuplet;
        if tk.0 > 1 && g.iter().all(|&i| events[i].beat.duration.tuplet == tk) && !stems.is_empty() {
            let x = (stems[0].0 + stems[stems.len() - 1].0) / 2.0;
            let y = if up { stems.iter().map(|s| s.1).fold(f32::MAX, f32::min) - 7.0 * z } else { stems.iter().map(|s| s.1).fold(f32::MIN, f32::max) + 8.0 * z };
            tuplet_marks.push((x, y, tk.0));
        }
    }
    for (x, y, n) in tuplet_marks {
        p.push(Prim::Text { x, y, text: n.to_string(), size: 10.5 * z, bold: false, anchor: Anchor::Center, role: Role::Ink, knockout: false });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pitches_are_spelled_in_the_key() {
        // F#4 with sharps, Gb4 with flats; middle C is C4.
        assert_eq!(spell(66, 0), (4 * 7 + 3, 1));
        assert_eq!(spell(66, -2), (4 * 7 + 4, -1));
        assert_eq!(spell(60, 0), (4 * 7, 0));
        // E4 sits on the treble bottom line, G2 on the bass bottom line.
        assert_eq!(spell(64, 0).0 - Clef::Treble.bottom(), 0);
        assert_eq!(spell(43, 0).0 - Clef::Bass.bottom(), 0);
    }

    #[test]
    fn key_signatures_alter_the_right_letters() {
        assert_eq!(key_alters(2), [1, 0, 0, 1, 0, 0, 0]); // F# C#
        assert_eq!(key_alters(-3), [0, 0, -1, 0, 0, -1, -1]); // Bb Eb Ab
        assert_eq!(key_alters(0), [0; 7]);
    }
}
