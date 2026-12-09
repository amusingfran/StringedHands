//! Guitar Pro and LilyPond → `Song`. Nothing outside this crate knows which file format a song came from.

pub mod bcfz;
mod dom;
pub mod gpif;
pub mod ly;
pub mod model;

pub use model::*;

use std::io::Read;
use std::path::Path;

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("I/O: {0}")]
    Io(#[from] std::io::Error),
    #[error("format: {0}")]
    Format(String),
    #[error("unsupported format: {0}")]
    Unsupported(String),
}

/// Parse a Guitar Pro file from memory, detecting the container by its first bytes.
pub fn read(bytes: &[u8]) -> Result<Song, Error> {
    if bytes.starts_with(b"BCFZ") || bytes.starts_with(b"BCFS") {
        gpif::parse(&bcfz::gpx_score(bytes)?)
    } else if bytes.starts_with(b"PK") {
        let mut z = zip::ZipArchive::new(std::io::Cursor::new(bytes)).map_err(|e| Error::Format(e.to_string()))?;
        let mut f = z.by_name("Content/score.gpif").map_err(|e| Error::Format(e.to_string()))?;
        let mut xml = Vec::new();
        f.read_to_end(&mut xml)?;
        gpif::parse(&xml)
    } else if bytes.starts_with(b"<?xml") || bytes.starts_with(b"<GPIF") {
        gpif::parse(bytes)
    } else if ly::sniff(bytes) {
        ly::parse(bytes)
    } else {
        Err(Error::Unsupported("GP3–GP5 binary files arrive with the guitarpro crate".into()))
    }
}

pub fn open(path: &Path) -> Result<Song, Error> {
    read(&std::fs::read(path)?)
}
