fn main() {
    let p = std::env::args().nth(1).unwrap();
    let b = std::fs::read(p).unwrap();
    let x = gp_format::bcfz::gpx_score(&b).unwrap();
    std::io::Write::write_all(&mut std::io::stdout(), &x).unwrap();
}
