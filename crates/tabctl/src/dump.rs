//! ASCII tablature.

use gp_format::{Song, Track};

const NAMES: [&str; 12] = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"];

pub fn pitch_name(p: u8) -> String {
    format!("{}{}", NAMES[p as usize % 12], p as i32 / 12 - 1)
}

/// One bar as lines, highest string first. Each beat column is as wide as its longest fret + 1.
fn bar_lines(track: &Track, bar: usize) -> Vec<String> {
    let strings = track.tuning.len();
    let mut lines = vec![String::new(); strings];
    let Some(b) = track.bars.get(bar) else { return lines };
    // Only the first voice is printed; a second voice is marked with '*' on the bar number.
    let Some(v) = b.voices.first() else {
        for l in &mut lines { l.push_str("----------------"); }
        return lines;
    };
    if v.beats.is_empty() {
        for l in &mut lines { l.push_str("----------------"); }
    }
    for beat in &v.beats {
        let cells: Vec<String> = (0..strings)
            .map(|s| {
                beat.notes.iter().find(|n| n.string as usize == s).map_or(String::new(), |n| {
                    let f = &n.effects;
                    let core = if f.dead { "x".to_string() } else if n.tie_destination { format!("({})", n.fret) } else { n.fret.to_string() };
                    let pre = if f.hammer_destination { "h" } else if f.slide != 0 { "/" } else { "" };
                    let post = if f.bend.is_some() { "b" } else if f.vibrato { "~" } else if f.harmonic { "<>" } else { "" };
                    format!("{pre}{core}{post}")
                })
            })
            .collect();
        // Proportional spacing: a quarter note is 4 columns, never narrower than the widest fret.
        let prop = (beat.duration.ticks() * 4 / gp_format::TPQ) as usize;
        let w = (cells.iter().map(|c| c.len()).max().unwrap_or(0) + 1).max(prop).max(2);
        for (s, cell) in cells.iter().enumerate() {
            let line = &mut lines[strings - 1 - s]; // highest string on top
            line.push('-');
            line.push_str(cell);
            line.push_str(&"-".repeat(w - 1 - cell.len()));
        }
    }
    lines
}

pub fn dump(song: &Song, track: usize, from: usize, to: usize, width: usize) -> String {
    let t = &song.tracks[track];
    let strings = t.tuning.len();
    let labels: Vec<String> = (0..strings).rev().map(|s| format!("{:<3}", pitch_name(t.tuning[s]))).collect();
    let mut out = String::new();
    let mut row: Vec<(usize, Vec<String>)> = Vec::new();
    let flush = |row: &mut Vec<(usize, Vec<String>)>, out: &mut String| {
        if row.is_empty() { return; }
        let mut header = "   ".to_string();
        for (n, lines) in row.iter() {
            let w = lines[0].len() + 1;
            let mb = &song.master_bars[*n];
            let two = if t.bars[*n].voices.len() > 1 { "*" } else { "" };
            let mut tag = format!("{}{} {}/{}", n + 1, two, mb.time_sig.0, mb.time_sig.1);
            if let Some(s) = &mb.section { tag.push_str(&format!(" [{s}]")); }
            if mb.repeat_start { tag.insert_str(0, "|:"); }
            if let Some(c) = mb.repeat_end { tag.push_str(&format!(" :|x{c}")); }
            if !mb.alt_endings.is_empty() { tag.push_str(&format!(" {:?}.", mb.alt_endings)); }
            for t in &mb.targets { tag.push_str(&format!(" {t:?}")); }
            for j in &mb.jumps { tag.push_str(&format!(" →{j:?}")); }
            header.push_str(&format!("{:<w$}", tag.chars().take(w).collect::<String>(), w = w));
        }
        out.push_str(header.trim_end());
        out.push('\n');
        for s in 0..strings {
            out.push_str(&labels[s]);
            out.push('|');
            for (_, lines) in row.iter() {
                out.push_str(&lines[s]);
                out.push('|');
            }
            out.push('\n');
        }
        out.push('\n');
        row.clear();
    };
    let mut used = 0;
    for b in from..to.min(song.master_bars.len()) {
        let mut lines = bar_lines(t, b);
        let tag_len = format!("{} {}/{}", b + 1, song.master_bars[b].time_sig.0, song.master_bars[b].time_sig.1).len() + 1;
        if let Some(cur) = lines.first().map(|l| l.len()) {
            if cur < tag_len { for l in &mut lines { l.push_str(&"-".repeat(tag_len - cur)); } }
        }
        let w = lines.first().map_or(0, |l| l.len()) + 1;
        if used + w > width && !row.is_empty() {
            flush(&mut row, &mut out);
            used = 0;
        }
        used += w;
        row.push((b, lines));
    }
    flush(&mut row, &mut out);
    out
}
