//! GP6 `.gpx` container: a BCFZ bit-stream (LZ77-like) wrapping a BCFS sector filesystem.
//! Written from the format description; no code was ported.

use crate::Error;

struct BitReader<'a> {
    data: &'a [u8],
    pos: usize, // bit position
}

impl<'a> BitReader<'a> {
    fn bit(&mut self) -> Option<u32> {
        let byte = *self.data.get(self.pos / 8)?;
        let b = (byte >> (7 - (self.pos % 8))) & 1;
        self.pos += 1;
        Some(b as u32)
    }
    /// MSB first.
    fn bits(&mut self, n: u32) -> Option<u32> {
        let mut v = 0;
        for i in (0..n).rev() {
            v |= self.bit()? << i;
        }
        Some(v)
    }
    /// LSB first.
    fn bits_rev(&mut self, n: u32) -> Option<u32> {
        let mut v = 0;
        for i in 0..n {
            v |= self.bit()? << i;
        }
        Some(v)
    }
}

/// Decompress a BCFZ payload (including its 4-byte magic) into the raw BCFS image.
pub fn decompress(src: &[u8]) -> Result<Vec<u8>, Error> {
    if src.len() < 8 || &src[..4] != b"BCFZ" {
        return Err(Error::Format("missing BCFZ header".into()));
    }
    let expected = u32::from_le_bytes(src[4..8].try_into().unwrap()) as usize;
    let mut out = Vec::with_capacity(expected);
    let mut r = BitReader { data: &src[8..], pos: 0 };
    while out.len() < expected {
        let Some(flag) = r.bit() else { break };
        if flag == 1 {
            let (Some(word), ) = (r.bits(4),) else { break };
            let (Some(offset), Some(size)) = (r.bits_rev(word), r.bits_rev(word)) else { break };
            let (offset, size) = (offset as usize, size as usize);
            if offset == 0 || offset > out.len() {
                return Err(Error::Format("BCFZ back-reference out of range".into()));
            }
            let start = out.len() - offset;
            for i in 0..offset.min(size) {
                out.push(out[start + i]);
            }
        } else {
            let Some(size) = r.bits_rev(2) else { break };
            for _ in 0..size {
                let Some(b) = r.bits(8) else { break };
                out.push(b as u8);
            }
        }
    }
    out.truncate(expected);
    Ok(out)
}

fn le32(d: &[u8], at: usize) -> Option<usize> {
    d.get(at..at + 4).map(|b| u32::from_le_bytes(b.try_into().unwrap()) as usize)
}

/// List the files of a BCFS image (with its 4-byte magic) as (name, bytes).
pub fn bcfs_files(img: &[u8]) -> Result<Vec<(String, Vec<u8>)>, Error> {
    if img.len() < 4 || &img[..4] != b"BCFS" {
        return Err(Error::Format("missing BCFS header".into()));
    }
    const SECTOR: usize = 0x1000;
    let d = &img[4..];
    let mut files = Vec::new();
    let mut off = SECTOR;
    while off + 3 < d.len() {
        if le32(d, off) == Some(2) {
            let name_bytes = &d[off + 4..(off + 4 + 127).min(d.len())];
            let end = name_bytes.iter().position(|&b| b == 0).unwrap_or(name_bytes.len());
            let name = String::from_utf8_lossy(&name_bytes[..end]).into_owned();
            let size = le32(d, off + 0x8C).unwrap_or(0);
            let mut data = Vec::with_capacity(size);
            let mut ptr = off + 0x94;
            while let Some(sector) = le32(d, ptr) {
                if sector == 0 {
                    break;
                }
                let s = sector * SECTOR;
                data.extend_from_slice(d.get(s..(s + SECTOR).min(d.len())).unwrap_or(&[]));
                ptr += 4;
            }
            data.truncate(size);
            files.push((name, data));
        }
        off += SECTOR;
    }
    Ok(files)
}

/// Extract `score.gpif` from a `.gpx` file.
pub fn gpx_score(bytes: &[u8]) -> Result<Vec<u8>, Error> {
    let img = if bytes.starts_with(b"BCFZ") { decompress(bytes)? } else { bytes.to_vec() };
    bcfs_files(&img)?
        .into_iter()
        .find(|(n, _)| n == "score.gpif")
        .map(|(_, d)| d)
        .ok_or_else(|| Error::Format("score.gpif not found in GPX".into()))
}
