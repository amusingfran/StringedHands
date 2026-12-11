//! Dump a track's layout to SVG for quick visual checks:
//!   cargo run -p score-layout --example svg -- <file> <tracks 1-based, comma-separated> <tab|rhythm> <width> <out.svg> [bars-limit]
use score_layout::*;

fn esc(s: &str) -> String { s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;") }

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let song = gp_format::open(std::path::Path::new(&a[1])).unwrap();
    let tracks: Vec<usize> = a[2].split(',').map(|t| t.parse::<usize>().unwrap() - 1).collect();
    let view = if a[3] == "tab" { View::Tab } else { View::TabRhythm };
    let width: f32 = a[4].parse().unwrap();
    let t0 = std::time::Instant::now();
    let l = layout_tracks(&song, &tracks, &Options { view, mode: Mode::Page, width, zoom: 1.0 });
    eprintln!("layout {} systems in {:.1} ms", l.systems.len(), t0.elapsed().as_secs_f64() * 1e3);
    let limit: usize = a.get(6).and_then(|x| x.parse().ok()).unwrap_or(usize::MAX);
    let systems: Vec<&System> = l.systems.iter().filter(|s| s.first_bar < limit).collect();
    let h = systems.last().map_or(100.0, |s| s.bottom + 20.0);
    let col = |r: &Role| match r {
        Role::Ink => "#11161C", Role::Muted => "#4A5565", Role::Staff => "#647082",
        Role::Accent(i) => ["#2452D6", "#B63220", "#9E4B06", "#0F6E40", "#B52150", "#6735C4", "#07687A", "#91400C"][*i as usize % 8],
    };
    let mut o = format!(r##"<svg xmlns="http://www.w3.org/2000/svg" width="{}" height="{h}" viewBox="0 0 {} {h}"><rect width="100%" height="100%" fill="#F7F8FA"/>"##, l.width, l.width);
    for s in systems {
        for p in &s.prims {
            match p {
                Prim::Line { x1, y1, x2, y2, width, role, dashed } => o += &format!(r##"<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{}" stroke-width="{width}"{}/>"##, col(role), if *dashed { r##" stroke-dasharray="3 3""## } else { "" }),
                Prim::Rect { x, y, w, h, role } => o += &format!(r##"<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{}"/>"##, col(role)),
                Prim::Notehead { x, y, w, cross: false, open, role } => o += &format!(r##"<ellipse cx="{x}" cy="{y}" rx="{}" ry="{}" transform="rotate(-20 {x} {y})" fill="{}" stroke="{}" stroke-width="{}"/>"##, if *open { w * 0.44 } else { w / 2.0 }, if *open { w * 0.28 } else { w * 0.34 }, if *open { "none" } else { col(role) }, col(role), if *open { w * 0.12 } else { 0.0 }),
                Prim::Notehead { x, y, w, cross: true, role, .. } => { let r = w * 0.4; o += &format!(r##"<path d="M{} {} L{} {} M{} {} L{} {}" stroke="{}" stroke-width="{}" stroke-linecap="round"/>"##, x - r, y - r * 0.85, x + r, y + r * 0.85, x - r, y + r * 0.85, x + r, y - r * 0.85, col(role), w * 0.13) }
                Prim::Circle { x, y, r, role } => o += &format!(r##"<circle cx="{x}" cy="{y}" r="{r}" fill="{}"/>"##, col(role)),
                Prim::Curve { x1, y1, cx1, cy1, cx2, cy2, x2, y2, width, role } => o += &format!(r##"<path d="M{x1} {y1} C{cx1} {cy1} {cx2} {cy2} {x2} {y2}" fill="none" stroke="{}" stroke-width="{width}"/>"##, col(role)),
                Prim::Text { x, y, text, size, bold, anchor, role, knockout } => {
                    let ta = match anchor { Anchor::Center => "middle", Anchor::Left => "start", Anchor::Right => "end" };
                    if *knockout {
                        let w = text.chars().count() as f32 * size * 0.62 + 4.0;
                        o += &format!(r##"<rect x="{}" y="{}" width="{w}" height="{}" fill="#F7F8FA"/>"##, x - w / 2.0, y - size * 0.55, size * 1.1);
                    }
                    o += &format!(r##"<text x="{x}" y="{}" font-family="-apple-system, Helvetica" font-size="{size}" font-weight="{}" text-anchor="{ta}" fill="{}">{}</text>"##, y + size * 0.36, if *bold { 600 } else { 400 }, col(role), esc(text));
                }
                // Same placement as the app: Bravura, baseline 0.355 em below y.
                Prim::Glyph { x, y, smufl, size, role, .. } => o += &format!(r##"<text x="{x}" y="{}" font-family="Bravura" font-size="{size}" text-anchor="middle" fill="{}">{}</text>"##, y + 0.355 * size, col(role), char::from_u32(*smufl).unwrap_or('?')),
            }
        }
    }
    o += "</svg>";
    std::fs::write(&a[5], o).unwrap();
}
