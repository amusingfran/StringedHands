//! Print an EPUB's title, spine length, cover and contents: `cargo run -p library --example epub_dump <file.epub>…`
fn main() {
    for a in std::env::args().skip(1) {
        match library::epub::Epub::open(std::path::Path::new(&a)) {
            Ok(mut b) => {
                println!("{} — {} · {} sections · cover {:?}", b.title, b.author, b.spine.len(), b.cover);
                for e in b.toc.iter().take(12) {
                    println!("  {}{} [§{}]", "  ".repeat(e.depth as usize), e.title, e.section + 1);
                }
                if b.toc.len() > 12 {
                    println!("  … {} entries", b.toc.len());
                }
                let first = b.spine[0].clone();
                println!("  first section {} bytes", b.resource(&first).map(|r| r.0.len()).unwrap_or(0));
            }
            Err(e) => println!("{a}: {e}"),
        }
    }
}
