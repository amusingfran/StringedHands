//! Unroll repeats, alternate endings and D.C./D.S./Coda into the list of master bars actually played.

use gp_format::{Jump, MasterBar, Target};

#[derive(Clone, Copy, PartialEq, Eq)]
enum Mode { Normal, AlCoda, AlDoubleCoda, AlFine }

fn find(bars: &[MasterBar], t: Target) -> Option<usize> {
    bars.iter().position(|b| b.targets.contains(&t))
}

/// Highest ending number in the contiguous run of alternate-ending bars around `i`.
fn last_ending(bars: &[MasterBar], i: usize) -> u8 {
    let mut lo = i;
    while lo > 0 && !bars[lo - 1].alt_endings.is_empty() && !bars[lo].repeat_start {
        lo -= 1;
    }
    let mut hi = i;
    while hi + 1 < bars.len() && !bars[hi + 1].alt_endings.is_empty() && !bars[hi + 1].repeat_start {
        hi += 1;
    }
    bars[lo..=hi].iter().flat_map(|b| b.alt_endings.iter().copied()).max().unwrap_or(1)
}

/// Master bar indices in the order they sound. A plain D.C./D.S. still honours a later "To Coda"
/// sign (Guitar Pro's playback rule; the corpus writes it that way).
/// Never loops forever: each jump is taken once
/// and the output is capped.
pub fn playback_order(bars: &[MasterBar]) -> Vec<usize> {
    let n = bars.len();
    let cap = n.saturating_mul(32).max(64);
    let mut out = Vec::with_capacity(n * 2);
    let (mut i, mut repeat_start, mut pass) = (0usize, 0usize, 1u8);
    let mut looping_back = false;
    let mut after_jump = false;
    let mut mode = Mode::Normal;
    let mut jumps_taken = vec![false; n];

    while i < n && out.len() < cap {
        let mb = &bars[i];
        if mb.repeat_start && !looping_back {
            repeat_start = i;
            pass = 1;
        }
        looping_back = false;

        if !mb.alt_endings.is_empty() {
            let wanted = if after_jump { last_ending(bars, i) } else { pass };
            if !mb.alt_endings.contains(&wanted) {
                i += 1;
                continue;
            }
        }
        out.push(i);

        if mode == Mode::AlFine && mb.targets.contains(&Target::Fine) {
            break;
        }
        if mode == Mode::AlCoda && mb.jumps.contains(&Jump::DaCoda) {
            if let Some(c) = find(bars, Target::Coda) {
                mode = Mode::Normal;
                i = c;
                continue;
            }
        }
        if mode == Mode::AlDoubleCoda && mb.jumps.contains(&Jump::DaDoubleCoda) {
            if let Some(c) = find(bars, Target::DoubleCoda) {
                mode = Mode::Normal;
                i = c;
                continue;
            }
        }

        if let Some(count) = mb.repeat_end.filter(|_| !after_jump) {
            if pass < count {
                pass += 1;
                i = repeat_start;
                looping_back = true;
                continue;
            }
            pass = 1;
            repeat_start = i + 1;
        }

        if !jumps_taken[i] {
            let jump = mb.jumps.iter().find_map(|j| {
                use Jump::*;
                let (target, m) = match j {
                    DaCapo => (Some(0), Mode::AlCoda),
                    DaCapoAlCoda => (Some(0), Mode::AlCoda),
                    DaCapoAlDoubleCoda => (Some(0), Mode::AlDoubleCoda),
                    DaCapoAlFine => (Some(0), Mode::AlFine),
                    DaSegno => (find(bars, Target::Segno), Mode::AlCoda),
                    DaSegnoAlCoda => (find(bars, Target::Segno), Mode::AlCoda),
                    DaSegnoAlDoubleCoda => (find(bars, Target::Segno), Mode::AlDoubleCoda),
                    DaSegnoAlFine => (find(bars, Target::Segno), Mode::AlFine),
                    DaSegnoSegno => (find(bars, Target::SegnoSegno), Mode::AlCoda),
                    DaSegnoSegnoAlCoda => (find(bars, Target::SegnoSegno), Mode::AlCoda),
                    DaSegnoSegnoAlDoubleCoda => (find(bars, Target::SegnoSegno), Mode::AlDoubleCoda),
                    DaSegnoSegnoAlFine => (find(bars, Target::SegnoSegno), Mode::AlFine),
                    DaCoda | DaDoubleCoda => return None,
                };
                target.map(|t| (t, m))
            });
            if let Some((t, m)) = jump {
                jumps_taken[i] = true;
                after_jump = true;
                mode = m;
                i = t;
                continue;
            }
        }
        i += 1;
    }
    out
}
