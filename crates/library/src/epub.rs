//! A small EPUB 2/3 reader: container → package (title, author, manifest, spine, cover) → table of
//! contents (EPUB 3 nav document, or the EPUB 2 NCX). Entries are read from the zip on demand and
//! nothing is extracted, so an open book costs one file handle and its central directory.

use std::collections::HashMap;
use std::fs::File;
use std::io::{BufReader, Read, Seek};
use std::path::Path;

use quick_xml::Reader;
use quick_xml::events::{BytesStart, Event};

use crate::{Error, Result};

#[derive(Debug, Clone, PartialEq)]
pub struct TocEntry {
    pub title: String,
    /// Zip path of the target, with `#fragment` when the entry points inside a section.
    pub href: String,
    /// 0 for top-level entries.
    pub depth: u32,
    /// Index of the target in the spine.
    pub section: u32,
}

pub struct Epub<R: Read + Seek = BufReader<File>> {
    zip: zip::ZipArchive<R>,
    pub title: String,
    pub author: String,
    /// Zip paths of the reading order.
    pub spine: Vec<String>,
    pub toc: Vec<TocEntry>,
    /// Zip path of the cover image, if the book names one.
    pub cover: Option<String>,
    media: HashMap<String, String>,
}

impl Epub {
    pub fn open(path: &Path) -> Result<Epub> { Epub::from_reader(BufReader::new(File::open(path)?)) }
}

impl<R: Read + Seek> Epub<R> {
    pub fn from_reader(r: R) -> Result<Epub<R>> {
        let zip = zip::ZipArchive::new(r).map_err(bad)?;
        let mut book =
            Epub { zip, title: String::new(), author: String::new(), spine: vec![], toc: vec![], cover: None, media: HashMap::new() };
        let container = parse(&book.raw("META-INF/container.xml").ok_or_else(|| invalid("no META-INF/container.xml"))?)?;
        let opf_path = container
            .find("rootfile")
            .and_then(|r| r.attr("full-path"))
            .ok_or_else(|| invalid("container.xml names no package"))?
            .to_string();
        let opf = parse(&book.raw(&opf_path).ok_or_else(|| invalid("package file missing"))?)?;
        let base = dir_of(&opf_path);

        if let Some(md) = opf.find("metadata") {
            book.title = md.find("title").map(|t| t.text.trim().to_string()).unwrap_or_default();
            book.author = md.find("creator").map(|t| t.text.trim().to_string()).unwrap_or_default();
        }
        let mut by_id: HashMap<String, (String, String, String)> = HashMap::new();
        if let Some(manifest) = opf.find("manifest") {
            for it in manifest.children.iter().filter(|c| c.tag == "item") {
                let (Some(id), Some(href)) = (it.attr("id"), it.attr("href")) else { continue };
                let path = join(base, href);
                let mt = it.attr("media-type").unwrap_or("").to_string();
                book.media.insert(path.clone(), mt.clone());
                by_id.insert(id.to_string(), (path, mt, it.attr("properties").unwrap_or("").to_string()));
            }
        }
        let spine_el = opf.find("spine");
        if let Some(sp) = spine_el {
            for r in sp.children.iter().filter(|c| c.tag == "itemref") {
                if let Some((p, _, _)) = r.attr("idref").and_then(|id| by_id.get(id)) {
                    book.spine.push(p.clone());
                }
            }
        }
        if book.spine.is_empty() {
            return Err(invalid("the book has an empty reading order"));
        }

        // Cover: EPUB 3 property, then the EPUB 2 <meta name="cover">, then an image named like one.
        let has = |p: &str| p.contains("cover-image");
        book.cover = by_id.values().find(|(_, _, pr)| has(pr)).map(|(p, _, _)| p.clone()).or_else(|| {
            let id = opf.find("metadata")?.children.iter().find(|m| m.tag == "meta" && m.attr("name") == Some("cover"))?.attr("content")?;
            by_id.get(id).map(|(p, _, _)| p.clone())
        });
        if book.cover.is_none() {
            let mut imgs: Vec<&(String, String, String)> =
                by_id.values().filter(|(p, mt, _)| mt.starts_with("image/") && p.to_lowercase().contains("cover")).collect();
            imgs.sort();
            book.cover = imgs.first().map(|(p, _, _)| p.clone());
        }

        // Contents: the EPUB 3 nav document, else the NCX.
        let nav = by_id.values().find(|(_, _, pr)| pr.split_whitespace().any(|w| w == "nav")).map(|(p, _, _)| p.clone());
        if let Some(nav) = nav
            && let Some(bytes) = book.raw(&nav)
            && let Ok(doc) = parse(&bytes)
        {
            book.toc = nav_toc(&doc, dir_of(&nav));
        }
        if book.toc.is_empty() {
            let ncx = spine_el
                .and_then(|s| s.attr("toc"))
                .and_then(|id| by_id.get(id))
                .or_else(|| by_id.values().find(|(_, mt, _)| mt == "application/x-dtbncx+xml"))
                .map(|(p, _, _)| p.clone());
            if let Some(ncx) = ncx
                && let Some(bytes) = book.raw(&ncx)
                && let Ok(doc) = parse(&bytes)
            {
                book.toc = ncx_toc(&doc, dir_of(&ncx));
            }
        }
        let index: HashMap<&str, u32> = book.spine.iter().enumerate().map(|(i, p)| (p.as_str(), i as u32)).collect();
        book.toc.retain_mut(|e| {
            let file = e.href.split('#').next().unwrap_or("");
            match index.get(file) {
                Some(&i) => {
                    e.section = i;
                    true
                }
                None => false,
            }
        });
        if book.title.is_empty() {
            book.title = "Untitled".into();
        }
        Ok(book)
    }

    /// The bytes of one entry (a zip path, `#fragment` ignored) and its media type.
    pub fn resource(&mut self, path: &str) -> Option<(Vec<u8>, String)> {
        let path = path.split('#').next().unwrap_or(path);
        let bytes = self.raw(path)?;
        let mt = self.media.get(path).filter(|m| !m.is_empty()).cloned().unwrap_or_else(|| mime_of(path).into());
        Some((bytes, mt))
    }

    fn raw(&mut self, path: &str) -> Option<Vec<u8>> {
        let mut f = self.zip.by_name(path).ok()?;
        let mut v = Vec::with_capacity(f.size() as usize);
        f.read_to_end(&mut v).ok()?;
        Some(v)
    }
}

fn bad(e: zip::result::ZipError) -> Error { Error::Invalid(format!("Not an EPUB: {e}")) }
fn invalid(why: &str) -> Error { Error::Invalid(format!("Not a readable EPUB: {why}.")) }

pub fn mime_of(path: &str) -> &'static str {
    match path.rsplit('.').next().unwrap_or("").to_lowercase().as_str() {
        "xhtml" | "xht" => "application/xhtml+xml",
        "html" | "htm" => "text/html",
        "css" => "text/css",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "svg" => "image/svg+xml",
        "webp" => "image/webp",
        "ttf" => "font/ttf",
        "otf" => "font/otf",
        "woff" => "font/woff",
        "woff2" => "font/woff2",
        "js" => "text/javascript",
        "xml" | "opf" | "ncx" => "application/xml",
        _ => "application/octet-stream",
    }
}

// MARK: Contents

/// EPUB 3: `<nav epub:type="toc">` with nested `<ol><li><a href>`.
fn nav_toc(doc: &El, base: &str) -> Vec<TocEntry> {
    let mut navs = Vec::new();
    doc.all("nav", &mut navs);
    let nav = navs.iter().find(|n| n.attr("type").is_some_and(|t| t.split_whitespace().any(|w| w == "toc"))).or(navs.first());
    let mut out = Vec::new();
    if let Some(nav) = nav
        && let Some(ol) = nav.find("ol")
    {
        nav_list(ol, base, 0, &mut out);
    }
    out
}

fn nav_list(ol: &El, base: &str, depth: u32, out: &mut Vec<TocEntry>) {
    for li in ol.children.iter().filter(|c| c.tag == "li") {
        if let Some(a) = li.children.iter().find(|c| c.tag == "a")
            && let Some(href) = a.attr("href")
        {
            let title = squash(&a.all_text());
            if !title.is_empty() {
                out.push(TocEntry { title, href: join_keep_fragment(base, href), depth, section: 0 });
            }
        }
        if let Some(sub) = li.children.iter().find(|c| c.tag == "ol") {
            nav_list(sub, base, depth + 1, out);
        }
    }
}

/// EPUB 2: `<navMap><navPoint><navLabel><text>…</text></navLabel><content src>`, nested.
fn ncx_toc(doc: &El, base: &str) -> Vec<TocEntry> {
    let mut out = Vec::new();
    if let Some(map) = doc.find("navMap") {
        ncx_points(map, base, 0, &mut out);
    }
    out
}

fn ncx_points(parent: &El, base: &str, depth: u32, out: &mut Vec<TocEntry>) {
    for p in parent.children.iter().filter(|c| c.tag == "navPoint") {
        let title = p.find("navLabel").and_then(|l| l.find("text")).map(|t| squash(&t.all_text())).unwrap_or_default();
        if let Some(src) = p.children.iter().find(|c| c.tag == "content").and_then(|c| c.attr("src"))
            && !title.is_empty()
        {
            out.push(TocEntry { title, href: join_keep_fragment(base, src), depth, section: 0 });
        }
        ncx_points(p, base, depth + 1, out);
    }
}

fn squash(s: &str) -> String { s.split_whitespace().collect::<Vec<_>>().join(" ") }

// MARK: Paths

fn dir_of(path: &str) -> &str { path.rfind('/').map(|i| &path[..i]).unwrap_or("") }

/// Resolve `href` against the directory `base`; drops the fragment and percent-decodes.
pub fn join(base: &str, href: &str) -> String {
    let href = href.split(['#', '?']).next().unwrap_or("");
    let href = percent_decode(href);
    let mut parts: Vec<&str> = if href.starts_with('/') { vec![] } else { base.split('/').filter(|s| !s.is_empty()).collect() };
    for seg in href.split('/') {
        match seg {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            s => parts.push(s),
        }
    }
    parts.join("/")
}

fn join_keep_fragment(base: &str, href: &str) -> String {
    let path = join(base, href);
    match href.split_once('#') {
        Some((_, f)) if !f.is_empty() => format!("{path}#{f}"),
        _ => path,
    }
}

fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%'
            && i + 2 < b.len()
            && let Ok(v) = u8::from_str_radix(std::str::from_utf8(&b[i + 1..i + 3]).unwrap_or("zz"), 16)
        {
            out.push(v);
            i += 3;
        } else {
            out.push(b[i]);
            i += 1;
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

// MARK: XML

/// Element tree with namespace prefixes dropped (`dc:title` → `title`, `epub:type` → `type`).
#[derive(Debug, Default)]
struct El {
    tag: String,
    attrs: Vec<(String, String)>,
    text: String,
    children: Vec<El>,
}

impl El {
    fn attr(&self, name: &str) -> Option<&str> { self.attrs.iter().find(|(k, _)| k == name).map(|(_, v)| v.as_str()) }

    /// First descendant (depth-first) with this tag.
    fn find(&self, tag: &str) -> Option<&El> {
        for c in &self.children {
            if c.tag == tag {
                return Some(c);
            }
            if let Some(f) = c.find(tag) {
                return Some(f);
            }
        }
        None
    }

    fn all<'a>(&'a self, tag: &str, out: &mut Vec<&'a El>) {
        for c in &self.children {
            if c.tag == tag {
                out.push(c);
            }
            c.all(tag, out);
        }
    }

    fn all_text(&self) -> String {
        let mut s = self.text.clone();
        for c in &self.children {
            s.push(' ');
            s.push_str(&c.all_text());
        }
        s
    }
}

fn local(name: &[u8]) -> String {
    let n = String::from_utf8_lossy(name);
    n.rsplit(':').next().unwrap_or(&n).to_string()
}

fn element(e: &BytesStart) -> El {
    El {
        tag: local(e.name().as_ref()),
        attrs: e
            .attributes()
            .flatten()
            .map(|a| {
                let v = a.unescape_value().map(|v| v.into_owned()).unwrap_or_else(|_| String::from_utf8_lossy(&a.value).into_owned());
                (local(a.key.as_ref()), v)
            })
            .collect(),
        ..El::default()
    }
}

/// Lenient: HTML entities that XML does not know (`&nbsp;`) are kept as written.
fn parse(xml: &[u8]) -> Result<El> {
    let mut r = Reader::from_reader(xml);
    r.config_mut().check_end_names = false;
    let mut stack: Vec<El> = vec![El::default()];
    let mut buf = Vec::new();
    loop {
        match r.read_event_into(&mut buf).map_err(|e| invalid(&e.to_string()))? {
            Event::Start(e) => stack.push(element(&e)),
            Event::Empty(e) => {
                let el = element(&e);
                if let Some(top) = stack.last_mut() {
                    top.children.push(el);
                }
            }
            Event::End(_) => {
                if stack.len() > 1 {
                    let el = stack.pop().unwrap();
                    stack.last_mut().unwrap().children.push(el);
                }
            }
            Event::Text(t) => {
                if let Some(top) = stack.last_mut() {
                    match t.unescape() {
                        Ok(s) => top.text.push_str(&s),
                        Err(_) => top.text.push_str(&String::from_utf8_lossy(&t).replace("&nbsp;", " ")),
                    }
                }
            }
            Event::CData(t) => {
                if let Some(top) = stack.last_mut() {
                    top.text.push_str(&String::from_utf8_lossy(&t));
                }
            }
            Event::Eof => break,
            _ => {}
        }
        buf.clear();
    }
    while stack.len() > 1 {
        let el = stack.pop().unwrap();
        stack.last_mut().unwrap().children.push(el);
    }
    Ok(stack.pop().unwrap())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Cursor, Write};
    use zip::write::SimpleFileOptions;

    fn book(files: &[(&str, &str)]) -> Epub<Cursor<Vec<u8>>> {
        let mut w = zip::ZipWriter::new(Cursor::new(Vec::new()));
        let o = SimpleFileOptions::default().compression_method(zip::CompressionMethod::Stored);
        for (name, text) in files {
            w.start_file(*name, o).unwrap();
            w.write_all(text.as_bytes()).unwrap();
        }
        Epub::from_reader(Cursor::new(w.finish().unwrap().into_inner())).unwrap()
    }

    const CONTAINER: &str = r#"<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#;

    #[test]
    fn epub3_nav_contents() {
        let opf = r#"<package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Finger Gym</dc:title><dc:creator>A Teacher</dc:creator></metadata>
            <manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="c1" href="Text/ch%201.xhtml" media-type="application/xhtml+xml"/>
            <item id="c2" href="Text/ch2.xhtml" media-type="application/xhtml+xml"/>
            <item id="img" href="Images/cover.jpg" media-type="image/jpeg" properties="cover-image"/></manifest>
            <spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>"#;
        let nav = r#"<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body>
            <nav epub:type="landmarks"><ol><li><a href="Text/ch2.xhtml">Wrong list</a></li></ol></nav>
            <nav epub:type="toc"><ol><li><a href="Text/ch%201.xhtml">Warm&nbsp;up</a>
              <ol><li><a href="Text/ch%201.xhtml#spider">Spider <b>1-2-3-4</b></a></li></ol></li>
              <li><a href="Text/ch2.xhtml">Stretches</a></li><li><a href="missing.xhtml">Gone</a></li></ol></nav></body></html>"#;
        let mut b = book(&[
            ("mimetype", "application/epub+zip"),
            ("META-INF/container.xml", CONTAINER),
            ("OEBPS/content.opf", opf),
            ("OEBPS/nav.xhtml", nav),
            ("OEBPS/Text/ch 1.xhtml", "<html/>"),
            ("OEBPS/Text/ch2.xhtml", "<html/>"),
            ("OEBPS/Images/cover.jpg", "JPEG"),
        ]);
        assert_eq!((b.title.as_str(), b.author.as_str()), ("Finger Gym", "A Teacher"));
        assert_eq!(b.spine, vec!["OEBPS/Text/ch 1.xhtml", "OEBPS/Text/ch2.xhtml"]);
        assert_eq!(b.cover.as_deref(), Some("OEBPS/Images/cover.jpg"));
        let toc: Vec<(&str, u32, u32)> = b.toc.iter().map(|e| (e.title.as_str(), e.depth, e.section)).collect();
        assert_eq!(toc, vec![("Warm up", 0, 0), ("Spider 1-2-3-4", 1, 0), ("Stretches", 0, 1)]);
        assert_eq!(b.toc[1].href, "OEBPS/Text/ch 1.xhtml#spider");
        let (bytes, mt) = b.resource("OEBPS/Images/cover.jpg").unwrap();
        assert_eq!((bytes.as_slice(), mt.as_str()), (&b"JPEG"[..], "image/jpeg"));
        assert!(b.resource("OEBPS/nothing.css").is_none());
    }

    #[test]
    fn epub2_ncx_contents_and_meta_cover() {
        let opf = r#"<package version="2.0"><metadata><dc:title>Old Book</dc:title><meta name="cover" content="cv"/></metadata>
            <manifest><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
            <item id="a" href="a.html" media-type="application/xhtml+xml"/><item id="cv" href="img/front.png" media-type="image/png"/></manifest>
            <spine toc="ncx"><itemref idref="a"/></spine></package>"#;
        let ncx = r#"<ncx><navMap><navPoint id="1"><navLabel><text>Part I</text></navLabel><content src="a.html"/>
            <navPoint id="2"><navLabel><text>Chapter 1</text></navLabel><content src="a.html#c1"/></navPoint></navPoint></navMap></ncx>"#;
        let b = book(&[
            ("META-INF/container.xml", &CONTAINER.replace("OEBPS/content.opf", "content.opf")),
            ("content.opf", opf),
            ("toc.ncx", ncx),
            ("a.html", "<html/>"),
        ]);
        assert_eq!(b.author, "");
        assert_eq!(b.cover.as_deref(), Some("img/front.png"));
        let toc: Vec<(&str, u32)> = b.toc.iter().map(|e| (e.title.as_str(), e.depth)).collect();
        assert_eq!(toc, vec![("Part I", 0), ("Chapter 1", 1)]);
    }

    #[test]
    fn paths_resolve() {
        assert_eq!(join("OEBPS/Text", "../Images/a%20b.png#x"), "OEBPS/Images/a b.png");
        assert_eq!(join("", "./a.xhtml"), "a.xhtml");
        assert_eq!(join("OEBPS", "/root.css"), "root.css");
    }
}
