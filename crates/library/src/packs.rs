//! Practice packs: a folder someone else put together (a teacher's 8-week programme, a warm-up set)
//! that drops into the data folder without touching what is already there.
//!
//! A pack is a folder with an optional `pack.md` (front matter `title`, `author`, `description`)
//! and any of the library folders: `Routines/`, `Playlists/`, `Notes/`, `Videos/`, `Tabs/`, `Audio/`,
//! `Methods/`. Each one is copied into the same folder of the library, under a subfolder named
//! after the pack (`Routines/<Pack>/…`), and links inside its Markdown files that point at the
//! pack's own files are rewritten to the new place. Links to files the pack does not carry (a book
//! the routine expects you to own) are left alone and reported, so the user knows what to bring.
//! Nothing is ever overwritten: a file that is already there is skipped and counted.

use std::collections::BTreeSet;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use crate::{AUDIO, METHODS, NOTES, PLAYLISTS, ROUTINES, TABS, VIDEOS, file_safe};

/// The folders a pack may carry, in the order they are copied.
pub const PACK_FOLDERS: &[&str] = &[ROUTINES, PLAYLISTS, NOTES, VIDEOS, TABS, AUDIO, METHODS];
pub const PACK_FILE: &str = "pack.md";

#[derive(Debug, Clone, Default, PartialEq)]
pub struct PackInfo {
    pub title: String,
    pub author: Option<String>,
    pub description: Option<String>,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct PackReport {
    pub info: PackInfo,
    /// Files written, relative to the data folder.
    pub copied: Vec<String>,
    /// Files left alone because a file of that name was already there.
    pub skipped: Vec<String>,
    /// Links the pack's routines use but the pack does not include, and the library does not have.
    pub missing: Vec<String>,
}

/// Reads `pack.md` (or names the pack after its folder).
pub fn pack_info(src: &Path) -> PackInfo {
    let fallback = src.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| "Pack".into());
    let mut info = PackInfo { title: fallback, ..Default::default() };
    let Ok(text) = fs::read_to_string(src.join(PACK_FILE)) else { return info };
    let mut lines = text.lines();
    if lines.next().map(str::trim) == Some("---") {
        for l in lines.by_ref() {
            let l = l.trim();
            if l == "---" {
                break;
            }
            let Some((k, v)) = l.split_once(':') else { continue };
            let v = v.trim().trim_matches('"').to_string();
            if v.is_empty() {
                continue;
            }
            match k.trim() {
                "title" => info.title = v,
                "author" => info.author = Some(v),
                "description" => info.description = Some(v),
                _ => {}
            }
        }
    }
    if info.description.is_none() {
        let body: Vec<&str> = lines.map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('#')).collect();
        if !body.is_empty() {
            info.description = Some(body.join(" "));
        }
    }
    info
}

/// Is `src` a pack? It needs at least one of the library folders.
pub fn is_pack(src: &Path) -> bool { PACK_FOLDERS.iter().any(|f| src.join(f).is_dir()) }

/// Copy the pack at `src` into the data folder `root`. See the module notes.
pub fn import_pack(src: &Path, root: &Path) -> io::Result<PackReport> {
    if !is_pack(src) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "Not a practice pack: it has none of Routines, Playlists, Notes, Videos, Tabs, Audio or Methods.",
        ));
    }
    let info = pack_info(src);
    let sub = file_safe(&info.title);
    let mut files: Vec<String> = Vec::new(); // pack-relative paths, "Routines/Week 1.md"
    for folder in PACK_FOLDERS {
        collect(src, &src.join(folder), &mut files)?;
    }
    let carried: BTreeSet<&str> = files.iter().map(String::as_str).collect();
    let mut report = PackReport { info, ..Default::default() };
    let mut missing = BTreeSet::new();
    for rel in &files {
        let dest_rel = relocate(rel, &sub);
        let dest = root.join(&dest_rel);
        if dest.exists() {
            report.skipped.push(dest_rel);
            continue;
        }
        if let Some(parent) = dest.parent() {
            fs::create_dir_all(parent)?;
        }
        if rel.ends_with(".md") {
            let text = fs::read_to_string(src.join(rel))?;
            let (text, wanted) = rewrite_links(&text, &carried, &sub);
            for w in wanted {
                if !root.join(&w).exists() {
                    missing.insert(w);
                }
            }
            fs::write(&dest, text)?;
        } else {
            fs::copy(src.join(rel), &dest)?;
        }
        report.copied.push(dest_rel);
    }
    report.missing = missing.into_iter().collect();
    Ok(report)
}

/// "Routines/Week 1.md" → "Routines/<Pack>/Week 1.md".
fn relocate(rel: &str, sub: &str) -> String {
    match rel.split_once('/') {
        Some((top, rest)) => format!("{top}/{sub}/{rest}"),
        None => rel.to_string(),
    }
}

/// Points `[[…]]` links at the pack's files to their new home. Returns the text and the links
/// that stay as they are (resources the pack expects the library to have).
fn rewrite_links(text: &str, carried: &BTreeSet<&str>, sub: &str) -> (String, Vec<String>) {
    let mut out = String::with_capacity(text.len());
    let mut others = Vec::new();
    let mut rest = text;
    while let Some(start) = rest.find("[[") {
        out.push_str(&rest[..start]);
        let after = &rest[start + 2..];
        let Some(end) = after.find("]]") else {
            out.push_str(&rest[start..]);
            rest = "";
            break;
        };
        let inner = &after[..end];
        let (path, anchor) = match inner.split_once('#') {
            Some((p, a)) => (p, Some(a)),
            None => (inner, None),
        };
        if carried.contains(path) {
            out.push_str("[[");
            out.push_str(&relocate(path, sub));
            if let Some(a) = anchor {
                out.push('#');
                out.push_str(a);
            }
            out.push_str("]]");
        } else {
            out.push_str("[[");
            out.push_str(inner);
            out.push_str("]]");
            if path.contains('/') && !path.starts_with("http") {
                others.push(path.to_string());
            }
        }
        rest = &after[end + 2..];
    }
    out.push_str(rest);
    (out, others)
}

fn collect(root: &Path, dir: &Path, out: &mut Vec<String>) -> io::Result<()> {
    let rd = match fs::read_dir(dir) {
        Ok(rd) => rd,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(e) => return Err(e),
    };
    let mut entries: Vec<PathBuf> = rd.filter_map(|e| e.ok().map(|e| e.path())).collect();
    entries.sort();
    for path in entries {
        let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
        if name.starts_with('.') || name.ends_with('~') {
            continue;
        }
        // Symlinks are not followed: a pack only brings its own files.
        let ft = fs::symlink_metadata(&path)?.file_type();
        if ft.is_dir() {
            collect(root, &path, out)?;
        } else if ft.is_file() {
            out.push(path.strip_prefix(root).unwrap_or(&path).to_string_lossy().replace('\\', "/"));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(p: &Path, s: &str) {
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(p, s).unwrap();
    }

    #[test]
    fn a_pack_lands_in_its_own_subfolders_with_links_fixed() {
        let src = tempfile::tempdir().unwrap();
        let lib = tempfile::tempdir().unwrap();
        let s = src.path();
        write(&s.join("pack.md"), "---\ntitle: Legato in 8 weeks\nauthor: A. Teacher\n---\nTwo routines a week.\n");
        write(
            &s.join("Routines/Week 1.md"),
            "# Week 1\n\n1. Slurs · 10 min · [[Tabs/Slurs.gp#bars=1-4]] · 80 bpm\n2. Book · 5 min · [[Methods/Speed.pdf#p=3]]\n",
        );
        write(&s.join("Tabs/Slurs.gp"), "gp");
        write(&lib.path().join("Routines/Legato in 8 weeks/Week 1.md"), "mine");

        let r = import_pack(s, lib.path()).unwrap();
        assert_eq!(r.info.title, "Legato in 8 weeks");
        assert_eq!(r.info.author.as_deref(), Some("A. Teacher"));
        assert_eq!(r.info.description.as_deref(), Some("Two routines a week."));
        assert_eq!(r.copied, vec!["Tabs/Legato in 8 weeks/Slurs.gp".to_string()]);
        // The routine already there is never overwritten.
        assert_eq!(r.skipped, vec!["Routines/Legato in 8 weeks/Week 1.md".to_string()]);
        assert_eq!(fs::read_to_string(lib.path().join("Routines/Legato in 8 weeks/Week 1.md")).unwrap(), "mine");

        fs::remove_file(lib.path().join("Routines/Legato in 8 weeks/Week 1.md")).unwrap();
        fs::remove_file(lib.path().join("Tabs/Legato in 8 weeks/Slurs.gp")).unwrap();
        let r = import_pack(s, lib.path()).unwrap();
        let text = fs::read_to_string(lib.path().join("Routines/Legato in 8 weeks/Week 1.md")).unwrap();
        assert!(text.contains("[[Tabs/Legato in 8 weeks/Slurs.gp#bars=1-4]]"), "{text}");
        assert!(text.contains("[[Methods/Speed.pdf#p=3]]"));
        // The book is the user's to bring.
        assert_eq!(r.missing, vec!["Methods/Speed.pdf".to_string()]);
    }

    #[test]
    fn a_folder_without_library_folders_is_not_a_pack() {
        let src = tempfile::tempdir().unwrap();
        write(&src.path().join("readme.txt"), "hi");
        assert!(import_pack(src.path(), src.path()).is_err());
    }
}
