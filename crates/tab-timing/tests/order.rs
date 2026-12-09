use gp_format::{Jump, MasterBar, Target};
use tab_timing::playback_order;

fn bars(n: usize) -> Vec<MasterBar> {
    (0..n).map(|_| MasterBar { time_sig: (4, 4), ..Default::default() }).collect()
}

#[test]
fn plain() {
    assert_eq!(playback_order(&bars(3)), vec![0, 1, 2]);
}

#[test]
fn simple_repeat_three_times() {
    let mut b = bars(4);
    b[1].repeat_start = true;
    b[2].repeat_end = Some(3);
    assert_eq!(playback_order(&b), vec![0, 1, 2, 1, 2, 1, 2, 3]);
}

#[test]
fn repeat_end_without_start_goes_to_beginning() {
    let mut b = bars(3);
    b[1].repeat_end = Some(2);
    assert_eq!(playback_order(&b), vec![0, 1, 0, 1, 2]);
}

#[test]
fn alternate_endings() {
    // |: 0 | 1 [1.] :| 2 [2.] | 3
    let mut b = bars(4);
    b[0].repeat_start = true;
    b[1].alt_endings = vec![1];
    b[1].repeat_end = Some(2);
    b[2].alt_endings = vec![2];
    assert_eq!(playback_order(&b), vec![0, 1, 0, 2, 3]);
}

#[test]
fn two_consecutive_repeats() {
    let mut b = bars(4);
    b[0].repeat_start = true;
    b[0].repeat_end = Some(2);
    b[2].repeat_start = true;
    b[2].repeat_end = Some(2);
    assert_eq!(playback_order(&b), vec![0, 0, 1, 2, 2, 3]);
}

#[test]
fn dal_segno_al_coda() {
    // 0 | 1 Segno | 2 "To Coda" | 3 D.S. al Coda | 4 Coda
    let mut b = bars(5);
    b[1].targets = vec![Target::Segno];
    b[2].jumps = vec![Jump::DaCoda];
    b[3].jumps = vec![Jump::DaSegnoAlCoda];
    b[4].targets = vec![Target::Coda];
    assert_eq!(playback_order(&b), vec![0, 1, 2, 3, 1, 2, 4]);
}

#[test]
fn repeats_are_not_taken_again_after_a_jump() {
    let mut b = bars(4);
    b[0].repeat_start = true;
    b[1].repeat_end = Some(2);
    b[3].jumps = vec![Jump::DaCapo];
    assert_eq!(playback_order(&b), vec![0, 1, 0, 1, 2, 3, 0, 1, 2, 3]);
}

#[test]
fn da_capo_al_fine() {
    let mut b = bars(4);
    b[1].targets = vec![Target::Fine];
    b[3].jumps = vec![Jump::DaCapoAlFine];
    assert_eq!(playback_order(&b), vec![0, 1, 2, 3, 0, 1]);
}

#[test]
fn plain_dal_segno_still_takes_to_coda() {
    let mut b = bars(5);
    b[1].targets = vec![Target::Segno];
    b[2].jumps = vec![Jump::DaCoda];
    b[3].jumps = vec![Jump::DaSegno];
    b[4].targets = vec![Target::Coda];
    assert_eq!(playback_order(&b), vec![0, 1, 2, 3, 1, 2, 4]);
}
