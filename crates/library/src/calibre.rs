//! A Calibre library as a read-only source of methods. Only `metadata.db` is read, opened
//! immutable (no lock, no journal), and nothing is ever written under the Calibre folder: tags the
//! user adds in Stringed Hands go to the data folder's `Tags.md`, exercises to `Methods/Calibre/`.

use std::path::Path;

use rusqlite::{Connection, OpenFlags};

use crate::Result;

/// Tags that mark a Calibre book as practice material when the user has not chosen any.
pub const DEFAULT_TAGS: &[&str] = &["Guitarra", "Guitar", "Partituras", "Sheet music", "Teoría musical", "Music theory", "Música", "Music"];

/// Formats Stringed Hands can show, best first. AZW3 is listed so the book is found, but it cannot be read.
pub const FORMATS: &[&str] = &["PDF", "EPUB", "AZW3"];

#[derive(Debug, Clone, PartialEq)]
pub struct CalibreBook {
    /// Absolute path of the chosen format.
    pub file: String,
    pub title: String,
    pub author: String,
    /// Calibre's own tags, as written there.
    pub tags: Vec<String>,
}

fn uri(path: &Path) -> String {
    let mut s = String::from("file:");
    for c in path.to_string_lossy().chars() {
        match c {
            ' ' => s.push_str("%20"),
            '%' => s.push_str("%25"),
            '?' => s.push_str("%3f"),
            '#' => s.push_str("%23"),
            c => s.push(c),
        }
    }
    s.push_str("?immutable=1");
    s
}

fn fold(s: &str) -> String {
    s.to_lowercase()
        .chars()
        .map(|c| match c {
            'á' | 'à' | 'ä' => 'a',
            'é' | 'è' | 'ë' => 'e',
            'í' | 'ì' | 'ï' => 'i',
            'ó' | 'ò' | 'ö' => 'o',
            'ú' | 'ù' | 'ü' => 'u',
            c => c,
        })
        .collect()
}

/// Books in the Calibre library at `root` that carry any of `want` (case and accents ignored);
/// every book when `want` is empty.
pub fn books(root: &Path, want: &[String]) -> Result<Vec<CalibreBook>> {
    let db = Connection::open_with_flags(uri(&root.join("metadata.db")), OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_URI)?;
    let want: Vec<String> = want.iter().map(|t| fold(t.trim())).filter(|t| !t.is_empty()).collect();
    let mut st = db.prepare(
        "SELECT b.id, b.title, b.path,
            COALESCE((SELECT group_concat(a.name, ' & ') FROM authors a JOIN books_authors_link l ON l.author = a.id WHERE l.book = b.id), ''),
            COALESCE((SELECT group_concat(t.name, char(31)) FROM tags t JOIN books_tags_link l ON l.tag = t.id WHERE l.book = b.id), '')
         FROM books b ORDER BY b.sort",
    )?;
    let rows: Vec<(i64, String, String, String, String)> =
        st.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)))?.collect::<rusqlite::Result<_>>()?;
    let mut fmt = db.prepare("SELECT upper(format), name FROM data WHERE book = ?1")?;
    let mut out = Vec::new();
    for (id, title, dir, author, tags) in rows {
        let tags: Vec<String> = tags.split('\u{1f}').filter(|t| !t.is_empty()).map(String::from).collect();
        if !want.is_empty() && !tags.iter().any(|t| want.contains(&fold(t))) {
            continue;
        }
        let have: Vec<(String, String)> = fmt.query_map([id], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<_>>()?;
        let Some((f, name)) = FORMATS.iter().find_map(|f| have.iter().find(|(h, _)| h == f)) else { continue };
        let file = root.join(&dir).join(format!("{name}.{}", f.to_lowercase()));
        if file.is_file() {
            out.push(CalibreBook { file: file.to_string_lossy().into_owned(), title, author, tags });
        }
    }
    Ok(out)
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use std::fs;

    /// A tiny Calibre library with the tables `books` reads.
    pub fn fake(root: &Path) {
        let db = Connection::open(root.join("metadata.db")).unwrap();
        db.execute_batch(
            "CREATE TABLE books (id INTEGER PRIMARY KEY, title TEXT, sort TEXT, path TEXT);
             CREATE TABLE authors (id INTEGER PRIMARY KEY, name TEXT);
             CREATE TABLE books_authors_link (book INTEGER, author INTEGER);
             CREATE TABLE tags (id INTEGER PRIMARY KEY, name TEXT);
             CREATE TABLE books_tags_link (book INTEGER, tag INTEGER);
             CREATE TABLE data (book INTEGER, format TEXT, name TEXT);
             INSERT INTO books VALUES (1, 'Speed Drills', 'Speed Drills', 'Troy Teacher/Speed Drills (1)'),
                                      (2, 'Quantum Optics', 'Quantum Optics', 'A Physicist/Quantum Optics (2)'),
                                      (3, 'Scale Book', 'Scale Book', 'Jo/Scale Book (3)'),
                                      (4, 'Kindle Only', 'Kindle Only', 'Jo/Kindle Only (4)');
             INSERT INTO authors VALUES (1, 'Troy Teacher'), (2, 'A Physicist'), (3, 'Jo');
             INSERT INTO books_authors_link VALUES (1, 1), (2, 2), (3, 3), (4, 3);
             INSERT INTO tags VALUES (1, 'Guitarra'), (2, 'Técnica'), (3, 'Óptica'), (4, 'Teoria Musical');
             INSERT INTO books_tags_link VALUES (1, 1), (1, 2), (2, 3), (3, 4), (4, 1);
             INSERT INTO data VALUES (1, 'EPUB', 'Speed Drills - Troy Teacher'), (1, 'PDF', 'Speed Drills - Troy Teacher'),
                                     (2, 'PDF', 'Quantum Optics - A Physicist'), (3, 'EPUB', 'Scale Book - Jo'), (4, 'AZW3', 'Kindle Only - Jo');",
        )
        .unwrap();
        for f in [
            "Troy Teacher/Speed Drills (1)/Speed Drills - Troy Teacher.pdf",
            "Troy Teacher/Speed Drills (1)/Speed Drills - Troy Teacher.epub",
            "A Physicist/Quantum Optics (2)/Quantum Optics - A Physicist.pdf",
            "Jo/Scale Book (3)/Scale Book - Jo.epub",
            "Jo/Kindle Only (4)/Kindle Only - Jo.azw3",
        ] {
            let p = root.join(f);
            fs::create_dir_all(p.parent().unwrap()).unwrap();
            fs::write(p, b"x").unwrap();
        }
    }

    #[test]
    fn picks_tagged_books_and_best_format() {
        let dir = tempfile::tempdir().unwrap();
        fake(dir.path());
        let want: Vec<String> = ["guitarra", "Teoría musical"].iter().map(|s| s.to_string()).collect();
        let b = books(dir.path(), &want).unwrap();
        let got: Vec<(&str, &str)> = b.iter().map(|b| (b.title.as_str(), b.file.rsplit('.').next().unwrap())).collect();
        assert_eq!(got, vec![("Kindle Only", "azw3"), ("Scale Book", "epub"), ("Speed Drills", "pdf")]);
        assert_eq!(b[2].tags, vec!["Guitarra", "Técnica"]);
        assert_eq!(b[2].author, "Troy Teacher");
        assert_eq!(books(dir.path(), &[]).unwrap().len(), 4);
    }
}
