fn main() {
    let p = std::env::args().nth(1).unwrap();
    let s = gp_format::open(std::path::Path::new(&p)).unwrap();
    for (i, t) in s.tracks.iter().enumerate() {
        let (mut n, mut drum, mut same, mut diff) = (0, 0, 0, 0);
        for b in &t.bars { for v in &b.voices { for be in &v.beats { for x in &be.notes {
            n += 1;
            if x.drum.is_some() { drum += 1; }
            if let (Some(m), Some(&open)) = (x.midi, t.tuning.get(x.string as usize)) {
                if m == open + t.capo + x.fret { same += 1 } else { diff += 1 }
            }
        }}}}
        println!("{i:2} {:28} prog {:3} ch {:2} perc {:5} notes {n:5} drum {drum:4} midi=tuning+fret {same} differ {diff}", t.name, t.program, t.channel, t.percussion);
    }
    println!("warnings: {}", s.warnings.len());
}
