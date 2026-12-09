//! Score position → cursor geometry (two CALayers in the app: the pulse band and the continuous line).

use gp_format::{Song, TPQ};

use crate::display::Layout;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Cursor {
    pub system: usize,
    /// Continuous playhead.
    pub x: f32,
    /// Current pulse of the time signature.
    pub band_x: f32,
    pub band_w: f32,
    pub top: f32,
    pub bottom: f32,
    /// 1-based pulse in the bar, for "Compás 14, tiempo 2".
    pub pulse: u32,
}

/// x of a tick inside a bar, interpolated through its columns.
pub fn x_at(l: &Layout, bar: usize, tick: u32) -> Option<(usize, f32)> {
    let lo = l.columns.partition_point(|c| c.bar < bar);
    let hi = l.columns.partition_point(|c| c.bar <= bar);
    let cols = &l.columns[lo..hi];
    let i = cols.partition_point(|c| c.tick <= tick).checked_sub(1)?;
    let c = cols[i];
    let frac = ((tick - c.tick) as f32 / c.ticks.max(1) as f32).clamp(0.0, 1.0);
    Some((c.system, c.x + l.note_dx + frac * c.width))
}

pub fn cursor_at(song: &Song, l: &Layout, bar: usize, tick: u32) -> Option<Cursor> {
    let mb = song.master_bars.get(bar)?;
    let (system, x) = x_at(l, bar, tick)?;
    let pulse_ticks = TPQ * 4 / mb.time_sig.1.max(1) as u32;
    let p0 = tick / pulse_ticks * pulse_ticks;
    let p1 = (p0 + pulse_ticks).min(mb.ticks());
    let (_, a) = x_at(l, bar, p0)?;
    // End of the pulse: next pulse's x, or the bar's right edge.
    let b = if p1 < mb.ticks() { x_at(l, bar, p1)?.1 } else { l.bars[bar].x + l.bars[bar].width };
    let s = &l.systems[system];
    let band_x = a - l.note_dx * 0.7;
    Some(Cursor { system, x, band_x, band_w: (b - l.note_dx * 0.7 - band_x).max(2.0), top: s.staff_top - 6.0, bottom: s.staff_bottom + 6.0, pulse: p0 / pulse_ticks + 1 })
}
