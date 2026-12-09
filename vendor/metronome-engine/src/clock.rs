//! Clock discipline: keep the metronome on real time.
//!
//! An audio interface counts samples with its own crystal, and that crystal is
//! never exactly right: tens of parts per million fast or slow is normal
//! (+89 ppm was measured on a USB interface, i.e. 5 ms gained every minute).
//! A metronome that simply counts device samples inherits that error and
//! walks away from any other time reference.
//!
//! `Discipline` watches the device clock against the computer's clock and
//! returns how many *timeline* samples should pass per *device* frame so that
//! timeline time equals real time. It is a small phase-locked loop: the rate
//! comes from a regression over the last minute, and a gentle phase term
//! removes whatever error the rate estimate leaves, so the error stays
//! bounded instead of growing.
//!
//! Pure arithmetic; runs on the control thread, never on the audio thread.

use std::collections::VecDeque;

use crate::mixer::ClockReading;

/// Seconds of history used for the rate estimate.
const WINDOW_S: f64 = 60.0;
/// History needed before correcting at all.
const MIN_SPAN_S: f64 = 4.0;
/// Time constant of the phase correction.
const TAU_S: f64 = 8.0;
/// Largest phase correction (the rate term is separate), as a fraction.
const MAX_PHASE: f64 = 300e-6;
/// A device this far from nominal is not drifting, it is at the wrong rate.
const MAX_RATE: f64 = 2000e-6;
/// Phase errors beyond this are a discontinuity (sleep, dropout): start over.
const RESET_S: f64 = 0.1;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct DisciplineState {
    /// Correction is being applied.
    pub locked: bool,
    /// Device clock rate against the host clock, in ppm (+ = device fast).
    pub device_ppm: f64,
    /// Timeline position minus where real time says it should be, in ms.
    pub phase_ms: f64,
    /// Seconds of history behind the estimate.
    pub span_s: f64,
}

pub struct Discipline {
    nominal: f64,
    obs: VecDeque<(f64, f64)>,
    /// Timeline position and host time the phase is measured from.
    anchor: Option<(f64, f64)>,
    state: DisciplineState,
}

impl Discipline {
    pub fn new(sample_rate: u32) -> Discipline {
        Discipline { nominal: sample_rate as f64, obs: VecDeque::new(), anchor: None, state: DisciplineState::default() }
    }

    pub fn state(&self) -> DisciplineState {
        self.state
    }

    pub fn reset(&mut self) {
        self.obs.clear();
        self.anchor = None;
        self.state = DisciplineState::default();
    }

    /// Feed one clock reading (a few per second) and get the step to use:
    /// timeline samples per device frame.
    pub fn observe(&mut self, r: ClockReading) -> f64 {
        let host = r.host_ns as f64 / 1e9;
        let dev = r.dev as f64;
        if let Some(&(d, h)) = self.obs.back() {
            if dev <= d || host <= h {
                // Clock went backwards or stood still: new stream.
                if dev < d || host < h {
                    self.reset();
                } else {
                    return self.step();
                }
            }
        }
        self.obs.push_back((dev, host));
        while self.obs.len() > 2 && host - self.obs[0].1 > WINDOW_S {
            self.obs.pop_front();
        }
        let span = host - self.obs[0].1;
        self.state.span_s = span;
        if span < MIN_SPAN_S {
            self.state.locked = false;
            return 1.0;
        }
        // Least squares slope of device frames against host seconds.
        let n = self.obs.len() as f64;
        let (d0, h0) = self.obs[0];
        let (mh, md) = self.obs.iter().fold((0.0, 0.0), |(a, b), &(d, h)| (a + (h - h0) / n, b + (d - d0) / n));
        let (num, den) = self.obs.iter().fold((0.0, 0.0), |(a, b), &(d, h)| {
            let x = h - h0 - mh;
            (a + x * (d - d0 - md), b + x * x)
        });
        let rate = if den > 0.0 { num / den } else { self.nominal };
        let ratio = rate / self.nominal;
        self.state.device_ppm = (ratio - 1.0) * 1e6;
        if (ratio - 1.0).abs() > MAX_RATE {
            self.state.locked = false;
            self.anchor = None;
            return 1.0;
        }
        let (a_pos, a_host) = *self.anchor.get_or_insert((r.pos, host));
        let mut err = r.pos - (a_pos + (host - a_host) * self.nominal);
        if err.abs() > RESET_S * self.nominal {
            self.anchor = Some((r.pos, host));
            err = 0.0;
        }
        self.state.phase_ms = err / self.nominal * 1e3;
        self.state.locked = true;
        self.step_for(ratio, err)
    }

    fn step_for(&self, ratio: f64, err: f64) -> f64 {
        let phase = (err / (self.nominal * TAU_S)).clamp(-MAX_PHASE, MAX_PHASE);
        (1.0 - phase) / ratio
    }

    fn step(&self) -> f64 {
        if self.state.locked {
            self.step_for(1.0 + self.state.device_ppm / 1e6, self.state.phase_ms / 1e3 * self.nominal)
        } else {
            1.0
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Simulate a device whose clock is `ppm` off, read twice a second with
    /// timestamp jitter, driven by the loop's own output.
    fn run(ppm: f64, jitter_us: f64, seconds: f64) -> (Vec<f64>, DisciplineState) {
        let sr = 48_000.0;
        let mut d = Discipline::new(48_000);
        let (mut dev, mut pos, mut host, mut step) = (0.0f64, 0.0f64, 0.0f64, 1.0f64);
        let mut seed = 12345u64;
        let mut errs = Vec::new();
        let mut origin: Option<(f64, f64)> = None;
        while host < seconds {
            let dt = 0.5;
            host += dt;
            // Whole frames only, without losing the fraction over time.
            let frames = (host * sr * (1.0 + ppm / 1e6)).floor() - dev;
            dev += frames;
            pos += frames * step;
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            let j = ((seed >> 33) as f64 / (1u64 << 31) as f64 - 0.5) * 2.0 * jitter_us * 1e-6;
            step = d.observe(ClockReading { dev: dev as u64, pos, host_ns: ((host + j) * 1e9) as u64 });
            if d.state().locked {
                let (p0, h0) = *origin.get_or_insert((pos, host));
                errs.push((pos - p0 - (host - h0) * sr) / sr * 1e3);
            }
        }
        (errs, d.state())
    }

    #[test]
    fn a_fast_device_is_held_on_real_time() {
        for ppm in [89.0, -120.0, 400.0, 0.0] {
            let (errs, st) = run(ppm, 100.0, 1800.0);
            assert!(st.locked);
            assert!((st.device_ppm - ppm).abs() < 3.0, "estimated {} for {ppm}", st.device_ppm);
            let worst = errs.iter().fold(0.0f64, |a, e| a.max(e.abs()));
            // Uncorrected, 89 ppm over 30 minutes is 160 ms.
            assert!(worst < 0.5, "{ppm} ppm: worst phase error {worst} ms");
            let tail = errs[errs.len() - 60..].iter().fold(0.0f64, |a, e| a.max(e.abs()));
            assert!(tail < 0.25, "{ppm} ppm: settled error {tail} ms");
        }
    }

    #[test]
    fn nothing_is_corrected_before_there_is_enough_history() {
        let mut d = Discipline::new(48_000);
        for i in 1..6u64 {
            let s = d.observe(ClockReading { dev: i * 24_000, pos: (i * 24_000) as f64, host_ns: i * 500_000_000 });
            assert_eq!(s, 1.0);
        }
    }

    #[test]
    fn a_wrong_sample_rate_is_not_chased() {
        let (errs, st) = run(5000.0, 50.0, 60.0);
        assert!(!st.locked && errs.is_empty());
    }
}
