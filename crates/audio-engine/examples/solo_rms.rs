//! Render each track of a song alone with a SoundFont and print how loud it is.
use audio_engine::{instrument::Instrument, render_offline_with, schedule::Score};
fn main() {
    let mut a = std::env::args().skip(1);
    let (song, sf) = (a.next().unwrap(), a.next().unwrap());
    let s = gp_format::open(std::path::Path::new(&song)).unwrap();
    let map = tab_timing::TimeMap::new(&s);
    let sr = 48_000;
    let font = std::sync::Arc::new(rustysynth::SoundFont::new(&mut std::fs::File::open(sf).unwrap()).unwrap());
    let frames = sr as usize * 90;
    for i in 0..s.tracks.len() {
        let score = Score::build(&s, &map, sr, Some(&[i]));
        let n = score.notes.len();
        let out = render_offline_with(score, Instrument::from_sound_font(&font, sr).unwrap(), 0.0, frames, &[512]);
        let rms = (out.iter().map(|x| x * x).sum::<f32>() / out.len() as f32).sqrt();
        println!("{i:2} {:34} notes {n:5} rms {:.4}", s.tracks[i].name, rms);
    }
}
