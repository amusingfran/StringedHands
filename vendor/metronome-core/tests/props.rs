use std::sync::Arc;

use metronome_core::*;
use proptest::prelude::*;

const SR: u32 = 48_000;

fn rdiv(num: u128, den: u128) -> u128 {
    (2 * num + den) / (2 * den)
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(200))]

    /// Any valid single-layer constant-tempo program: every click equals the
    /// closed-form exact position, the count is complete, order is monotonic.
    #[test]
    fn single_layer_matches_closed_form(
        m in 20_000u32..400_000,
        pulses in 1u32..=16,
        subdiv in 1u32..=6,
        span_n in 1u32..=16,
        span_d in 1u32..=4,
        seconds in 1u64..120,
    ) {
        let span = Ratio::new(span_n as u128, span_d as u128).unwrap();
        let mut s = Section::new(Tempo::Constant(m), span);
        let mut l = Layer::new(pulses, span);
        l.subdiv = subdiv;
        s.layers.push(l);
        let tl = match Timeline::new(Program::new(vec![s], true), SR) {
            Ok(t) => Arc::new(t),
            Err(ProgramError::TooDense { .. }) => return Ok(()),
            Err(e) => panic!("unexpected {e:?}"),
        };
        let limit = seconds * SR as u64;
        let ev = events_until(&tl, 0, limit);
        let per = (pulses * subdiv) as u128;
        let mut prev = 0;
        for (n, e) in ev.iter().enumerate() {
            let exact = rdiv(
                n as u128 * span_n as u128 * 60_000 * SR as u128,
                per * span_d as u128 * m as u128,
            );
            prop_assert_eq!(e.sample as u128, exact);
            prop_assert!(e.sample >= prev);
            prev = e.sample;
        }
        // Completeness: the next click must start at or after the limit.
        let n = ev.len() as u128;
        let next = rdiv(
            n * span_n as u128 * 60_000 * SR as u128,
            per * span_d as u128 * m as u128,
        );
        prop_assert!(next >= limit as u128);
    }

    /// Merging layers never loses or reorders events.
    #[test]
    fn multi_layer_is_ordered_and_complete(
        m in 40_000u32..300_000,
        a in 1u32..=13,
        b in 1u32..=13,
        bars in 1u128..=8,
    ) {
        let span = Ratio::int(4);
        let mut s = Section::new(Tempo::Constant(m), span);
        s.layers.push(Layer::new(a, span));
        s.layers.push(Layer::new(b, span));
        let tl = Arc::new(Timeline::new(Program::new(vec![s], true), SR).unwrap());
        // One bar = 4 beats; stop exactly after `bars` bars.
        let limit = rdiv(bars * 4 * 60_000 * SR as u128, m as u128) as u64;
        let ev = events_until(&tl, 0, limit);
        for w in ev.windows(2) {
            prop_assert!(w[1].sample >= w[0].sample);
        }
        // Each layer contributes (clicks per bar * bars) events before the
        // final downbeat (which sits at/after the limit).
        let la = ev.iter().filter(|e| e.layer == 0).count() as u128;
        let lb = ev.iter().filter(|e| e.layer == 1).count() as u128;
        prop_assert_eq!(la, a as u128 * bars);
        prop_assert_eq!(lb, b as u128 * bars);
    }
}
