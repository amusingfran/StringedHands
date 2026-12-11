//! Stringed Hands MCP server: lets an assistant (Claude Desktop, Claude Code, any MCP client) read a
//! Stringed Hands data folder and help plan practice. It speaks MCP over stdio, one JSON-RPC message per
//! line, and touches only the data folder: Markdown in, Markdown out, the same files the app uses.
//!
//! It never deletes or overwrites: new routines need a free name (or `overwrite: true`), packs
//! skip files that exist, reminders are appended.
//!
//!   stringhub-mcp [--data <folder>]     (default: $STRINGHUB_DATA, else ~/Guitar)

use std::io::{self, BufRead, Write};
use std::path::{Component, Path, PathBuf};

use journal::Journal;
use library::{Kind, Library, packs};
use serde_json::{Value, json};

const PROTOCOL: &str = "2025-06-18";

fn main() {
    let root = data_folder(std::env::args().collect());
    let mut server = Server::new(root);
    let stdin = io::stdin();
    let mut out = io::stdout().lock();
    for line in stdin.lock().lines() {
        let Ok(line) = line else { break };
        if line.trim().is_empty() {
            continue;
        }
        if let Some(reply) = server.handle_line(&line) {
            let _ = writeln!(out, "{reply}");
            let _ = out.flush();
        }
    }
}

fn data_folder(args: Vec<String>) -> PathBuf {
    if let Some(i) = args.iter().position(|a| a == "--data") {
        if let Some(p) = args.get(i + 1) {
            return PathBuf::from(p);
        }
    }
    if let Ok(p) = std::env::var("STRINGHUB_DATA") {
        if !p.is_empty() {
            return PathBuf::from(p);
        }
    }
    PathBuf::from(std::env::var("HOME").unwrap_or_default()).join("Guitar")
}

/// Today in local time, "2026-12-11".
fn today() -> String {
    // SAFETY: time(NULL) and localtime_r write only to the struct we pass.
    unsafe {
        let t = libc::time(std::ptr::null_mut());
        let mut tm: libc::tm = std::mem::zeroed();
        libc::localtime_r(&t, &mut tm);
        format!("{:04}-{:02}-{:02}", tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday)
    }
}

struct Server {
    root: PathBuf,
    journal: Journal,
    library: Option<Library>,
    today: fn() -> String,
}

impl Server {
    fn new(root: PathBuf) -> Server { Server { journal: Journal::new(&root), root, library: None, today } }

    /// The index, built in memory on first use and refreshed on each call (only changed files are read).
    fn lib(&mut self) -> Result<&Library, String> {
        if self.library.is_none() {
            self.library = Some(Library::in_memory(&self.root).map_err(|e| e.to_string())?);
        }
        let lib = self.library.as_mut().expect("just set");
        lib.refresh().map_err(|e| e.to_string())?;
        Ok(lib)
    }

    fn handle_line(&mut self, line: &str) -> Option<String> {
        let msg: Value = match serde_json::from_str(line) {
            Ok(v) => v,
            Err(e) => return Some(error(Value::Null, -32700, &format!("Parse error: {e}")).to_string()),
        };
        let id = msg.get("id").cloned();
        let method = msg.get("method").and_then(Value::as_str).unwrap_or("");
        let params = msg.get("params").cloned().unwrap_or(Value::Null);
        // Notifications (no id) get no answer.
        let id = id?;
        let reply = match method {
            "initialize" => ok(
                id,
                json!({
                    "protocolVersion": PROTOCOL,
                    "capabilities": { "tools": {} },
                    "serverInfo": { "name": "stringed-hands", "version": env!("CARGO_PKG_VERSION") },
                    "instructions": "Stringed Hands is a guitar practice app. Its data folder holds routines (Routines/*.md), the practice journal (Journal/YYYY-MM-DD.md), notes, tabs, method books and videos. Use these tools to see what the user practises and to write routines in Stringed Hands's format. The user owns the programme: propose, and write files only when asked."
                }),
            ),
            "ping" => ok(id, json!({})),
            "tools/list" => ok(id, json!({ "tools": tools() })),
            "tools/call" => {
                let name = params.get("name").and_then(Value::as_str).unwrap_or("").to_string();
                let args = params.get("arguments").cloned().unwrap_or(json!({}));
                match self.call(&name, &args) {
                    Ok(text) => ok(id, json!({ "content": [{ "type": "text", "text": text }] })),
                    Err(e) => ok(id, json!({ "content": [{ "type": "text", "text": e }], "isError": true })),
                }
            }
            _ => error(id, -32601, &format!("Unknown method {method}")),
        };
        Some(reply.to_string())
    }

    fn call(&mut self, name: &str, a: &Value) -> Result<String, String> {
        let s = |k: &str| a.get(k).and_then(Value::as_str).map(str::to_string);
        match name {
            "search_library" => {
                let q = s("query").ok_or("query is required")?;
                let limit = a.get("limit").and_then(Value::as_u64).unwrap_or(25).min(200) as u32;
                let items = self.lib()?.search(&q, limit).map_err(|e| e.to_string())?;
                Ok(pretty(items.iter().map(item_json).collect::<Vec<_>>()))
            }
            "list_library" => {
                let k = s("kind").unwrap_or_else(|| "routine".into());
                let kind = Kind::from_code(&k).ok_or(format!("Unknown kind {k}"))?;
                let items = self.lib()?.list(kind).map_err(|e| e.to_string())?;
                Ok(pretty(items.iter().map(item_json).collect::<Vec<_>>()))
            }
            "read_routine" => {
                let p = safe_rel(&s("path").ok_or("path is required")?)?;
                let r = self.lib()?.routine(&p).map_err(|e| e.to_string())?;
                let blocks: Vec<Value> = r
                    .blocks
                    .iter()
                    .map(|b| {
                        json!({ "title": b.title, "minutes": b.minutes, "resource": b.resource, "anchor": b.anchor,
                                "companion": b.companion, "bpm": b.bpm, "bars": b.bars.map(|(x, y)| format!("{x}-{y}")), "note": b.note })
                    })
                    .collect();
                let total: f64 = r.blocks.iter().map(|b| b.minutes).sum();
                Ok(pretty(json!({ "title": r.title, "tags": r.tags, "total_minutes": total, "blocks": blocks, "problems": r.problems })))
            }
            "write_routine" => {
                let title = s("title").ok_or("title is required")?;
                let body = s("markdown").ok_or("markdown is required")?;
                let overwrite = a.get("overwrite").and_then(Value::as_bool).unwrap_or(false);
                let r = library::files::parse_routine(&title, &body);
                if r.blocks.is_empty() {
                    return Err(format!(
                        "No blocks found. Write one per line: `1. Title · 10 min · [[Tabs/x.gp]] · 90 bpm · bars 1-4 · note`. Problems: {:?}",
                        r.problems
                    ));
                }
                let rel = format!("{}/{}.md", library::ROUTINES, library::file_safe(&title));
                let path = self.root.join(&rel);
                if path.exists() && !overwrite {
                    return Err(format!("{rel} already exists. Pick another title, or pass overwrite: true if the user asked to replace it."));
                }
                std::fs::create_dir_all(path.parent().expect("has parent")).map_err(|e| e.to_string())?;
                std::fs::write(&path, &body).map_err(|e| e.to_string())?;
                let total: f64 = r.blocks.iter().map(|b| b.minutes).sum();
                Ok(format!(
                    "Saved {rel}: {} blocks, {total} min.{}",
                    r.blocks.len(),
                    if r.problems.is_empty() { String::new() } else { format!(" Lines not understood: {:?}", r.problems) }
                ))
            }
            "practice_stats" => {
                let today = (self.today)();
                let t = self.journal.totals(&today).map_err(|e| e.to_string())?;
                let days = a.get("days").and_then(Value::as_u64).unwrap_or(30).clamp(1, 366) as i64;
                let from = journal::day_number(&today).unwrap_or(0) - days + 1;
                let by_day: Vec<Value> = self
                    .journal
                    .minutes_by_day()
                    .map_err(|e| e.to_string())?
                    .into_iter()
                    .filter(|(d, _)| journal::day_number(d).is_some_and(|n| n >= from))
                    .map(|(d, m)| json!({ "date": d, "minutes": m }))
                    .collect();
                // Minutes and best tempo per resource over the same window.
                let mut per: std::collections::BTreeMap<String, (u32, Option<u32>, String)> = Default::default();
                for (d, e) in self.journal.entries().map_err(|e| e.to_string())? {
                    if journal::day_number(&d).is_some_and(|n| n >= from) {
                        let slot = per.entry(e.resource.clone()).or_insert((0, None, d.clone()));
                        slot.0 += e.minutes;
                        slot.1 = slot.1.max(e.bpm);
                        slot.2 = d;
                    }
                }
                let mut top: Vec<_> = per.into_iter().collect();
                top.sort_by(|a, b| b.1.0.cmp(&a.1.0));
                let top: Vec<Value> = top
                    .into_iter()
                    .take(25)
                    .map(|(r, (m, bpm, last))| json!({ "resource": r, "minutes": m, "max_bpm": bpm, "last_practised": last }))
                    .collect();
                Ok(pretty(json!({
                    "today": today, "minutes_today": t.today, "minutes_last_7_days": t.week, "streak_days": t.streak,
                    "days": by_day, "resources": top
                })))
            }
            "resource_history" => {
                let r = s("resource").ok_or("resource is required")?;
                let rows = self.journal.history(&r, 60).map_err(|e| e.to_string())?;
                let notes = self.journal.notes(&r).unwrap_or_default();
                let rows: Vec<Value> = rows.iter().map(|h| json!({ "date": h.date, "minutes": h.minutes, "max_bpm": h.max_bpm })).collect();
                Ok(pretty(json!({ "resource": r, "sessions": rows, "notes": notes })))
            }
            "read_journal" => {
                let d = s("date").unwrap_or_else(|| (self.today)());
                let text = self.journal.day(&d).map_err(|e| e.to_string())?;
                Ok(if text.trim().is_empty() { format!("Nothing logged on {d}.") } else { text })
            }
            "read_file" => {
                let p = safe_rel(&s("path").ok_or("path is required")?)?;
                if !p.ends_with(".md") {
                    return Err("Only Markdown files (.md) can be read; tabs and books are opened in Stringed Hands.".into());
                }
                std::fs::read_to_string(self.root.join(&p)).map_err(|e| format!("{p}: {e}"))
            }
            "list_reminders" => {
                let rs = self.journal.reminders().map_err(|e| e.to_string())?;
                let rs: Vec<Value> = rs
                    .iter()
                    .filter(|r| !r.done)
                    .map(|r| json!({ "text": r.text, "resource": r.resource, "date": r.date }))
                    .collect();
                Ok(pretty(rs))
            }
            "add_reminder" => {
                let text = s("text").ok_or("text is required")?;
                let added = self.journal.add_reminder(&text, s("resource").as_deref(), s("date").as_deref()).map_err(|e| e.to_string())?;
                Ok(if added { "Added.".into() } else { "Already there.".into() })
            }
            "import_pack" => {
                let src = PathBuf::from(s("folder").ok_or("folder is required")?);
                let r = packs::import_pack(&src, &self.root).map_err(|e| e.to_string())?;
                Ok(pretty(json!({
                    "title": r.info.title, "author": r.info.author, "description": r.info.description,
                    "copied": r.copied, "skipped_existing": r.skipped, "missing_resources": r.missing
                })))
            }
            _ => Err(format!("Unknown tool {name}")),
        }
    }
}

/// A path inside the data folder: relative, no `..`.
fn safe_rel(p: &str) -> Result<String, String> {
    let path = Path::new(p);
    if path.is_absolute() || path.components().any(|c| !matches!(c, Component::Normal(_))) {
        return Err(format!("{p}: give a path inside the data folder, like Routines/Daily.md"));
    }
    Ok(p.to_string())
}

fn item_json(i: &library::Item) -> Value {
    json!({ "kind": i.kind.code(), "path": i.path, "title": i.title, "location": i.location, "anchor": i.anchor, "tags": i.tags })
}

fn pretty(v: impl Into<Value>) -> String { serde_json::to_string_pretty(&v.into()).unwrap_or_default() }

fn ok(id: Value, result: Value) -> Value { json!({ "jsonrpc": "2.0", "id": id, "result": result }) }

fn error(id: Value, code: i64, message: &str) -> Value {
    json!({ "jsonrpc": "2.0", "id": id, "error": { "code": code, "message": message } })
}

fn tools() -> Value {
    let routine_format = "Stringed Hands routine format: optional front matter (`---\\ntitle: …\\ntags: [a, b]\\n---`), a `# Title`, then one block per numbered line: `1. Block title · 10 min · [[Methods/Book.pdf#p=34]] · [[Tabs/Song.gp]] · 90 bpm · bars 13-16 · a short note`. Only the title and time are required. Links are paths inside the data folder, as search_library returns them.";
    json!([
        { "name": "search_library", "description": "Full-text search over tabs, method books (and their chapters and marked exercises), videos, routines, notes and the journal.",
          "inputSchema": { "type": "object", "properties": { "query": { "type": "string" }, "limit": { "type": "integer" } }, "required": ["query"] } },
        { "name": "list_library", "description": "List everything of one kind: tab, method, chapter, exercise, video, segment, playlist, routine, journal, note or audio.",
          "inputSchema": { "type": "object", "properties": { "kind": { "type": "string", "enum": ["tab","method","chapter","exercise","video","segment","playlist","routine","journal","note","audio"] } }, "required": ["kind"] } },
        { "name": "read_routine", "description": "Read a routine as blocks (title, minutes, linked resources, tempo, bars, note).",
          "inputSchema": { "type": "object", "properties": { "path": { "type": "string", "description": "e.g. Routines/Daily.md" } }, "required": ["path"] } },
        { "name": "write_routine", "description": format!("Save a new routine in Routines/. Only when the user asked for it. {routine_format}"),
          "inputSchema": { "type": "object", "properties": { "title": { "type": "string" }, "markdown": { "type": "string" }, "overwrite": { "type": "boolean", "description": "Replace a routine of the same name. Only if the user said so." } }, "required": ["title", "markdown"] } },
        { "name": "practice_stats", "description": "Minutes today, over the last 7 days and the streak, minutes per day, and per resource: minutes, best tempo and last day practised.",
          "inputSchema": { "type": "object", "properties": { "days": { "type": "integer", "description": "Window, default 30" } } } },
        { "name": "resource_history", "description": "Sessions (date, minutes, best tempo) and the user's notes for one tab, book page or video.",
          "inputSchema": { "type": "object", "properties": { "resource": { "type": "string", "description": "As practice_stats lists it, e.g. Tabs/Song.gp" } }, "required": ["resource"] } },
        { "name": "read_journal", "description": "One day of the practice journal (default today).",
          "inputSchema": { "type": "object", "properties": { "date": { "type": "string", "description": "YYYY-MM-DD" } } } },
        { "name": "read_file", "description": "Read a Markdown file in the data folder: Profile.md, Techniques.md, Tags.md, a note, a playlist.",
          "inputSchema": { "type": "object", "properties": { "path": { "type": "string" } }, "required": ["path"] } },
        { "name": "list_reminders", "description": "Open reminders.", "inputSchema": { "type": "object", "properties": {} } },
        { "name": "add_reminder", "description": "Add a reminder to the user's list.",
          "inputSchema": { "type": "object", "properties": { "text": { "type": "string" }, "resource": { "type": "string" }, "date": { "type": "string" } }, "required": ["text"] } },
        { "name": "import_pack", "description": "Import a practice pack (a folder with Routines/, Playlists/, Notes/, Tabs/… and an optional pack.md) into the data folder. Never overwrites; reports resources the pack expects the user to have.",
          "inputSchema": { "type": "object", "properties": { "folder": { "type": "string", "description": "Absolute path of the pack folder" } }, "required": ["folder"] } }
    ])
}

#[cfg(test)]
mod tests {
    use super::*;

    fn server() -> (tempfile::TempDir, Server) {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir_all(dir.path().join("Journal")).unwrap();
        std::fs::write(dir.path().join("Journal/2026-12-10.md"), "# Thursday\n\n- 21:00 · Tabs/Song.gp · 20 min · 96 bpm\n").unwrap();
        std::fs::write(dir.path().join("Journal/2026-12-11.md"), "- 09:00 · Tabs/Song.gp · 15 min · 100 bpm\n").unwrap();
        let mut s = Server::new(dir.path().to_path_buf());
        s.today = || "2026-12-11".into();
        (dir, s)
    }

    fn call(s: &mut Server, id: u32, method: &str, params: Value) -> Value {
        let line = json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params }).to_string();
        serde_json::from_str(&s.handle_line(&line).unwrap()).unwrap()
    }

    fn text(v: &Value) -> String { v["result"]["content"][0]["text"].as_str().unwrap().to_string() }

    #[test]
    fn handshake_and_tool_list() {
        let (_d, mut s) = server();
        let r = call(&mut s, 1, "initialize", json!({ "protocolVersion": PROTOCOL, "capabilities": {}, "clientInfo": { "name": "t", "version": "0" } }));
        assert_eq!(r["result"]["serverInfo"]["name"], "stringed-hands");
        assert!(s.handle_line(r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#).is_none());
        let r = call(&mut s, 2, "tools/list", json!({}));
        assert_eq!(r["result"]["tools"].as_array().unwrap().len(), 11);
    }

    #[test]
    fn stats_read_the_journal() {
        let (_d, mut s) = server();
        let r = call(&mut s, 1, "tools/call", json!({ "name": "practice_stats", "arguments": {} }));
        let v: Value = serde_json::from_str(&text(&r)).unwrap();
        assert_eq!(v["minutes_today"], 15);
        assert_eq!(v["streak_days"], 2);
        assert_eq!(v["resources"][0]["minutes"], 35);
        assert_eq!(v["resources"][0]["max_bpm"], 100);
    }

    #[test]
    fn routines_are_written_once_and_read_back() {
        let (d, mut s) = server();
        let md = "# Morning\n\n1. Warm-up · 10 min\n2. Song · 15 min · [[Tabs/Song.gp]] · 90 bpm · bars 1-8\n";
        let r = call(&mut s, 1, "tools/call", json!({ "name": "write_routine", "arguments": { "title": "Morning", "markdown": md } }));
        assert!(text(&r).starts_with("Saved Routines/Morning.md: 2 blocks, 25 min."), "{}", text(&r));
        let again = call(&mut s, 2, "tools/call", json!({ "name": "write_routine", "arguments": { "title": "Morning", "markdown": md } }));
        assert_eq!(again["result"]["isError"], true);
        assert_eq!(std::fs::read_to_string(d.path().join("Routines/Morning.md")).unwrap(), md);
        let r = call(&mut s, 3, "tools/call", json!({ "name": "read_routine", "arguments": { "path": "Routines/Morning.md" } }));
        let v: Value = serde_json::from_str(&text(&r)).unwrap();
        assert_eq!(v["total_minutes"], 25.0);
        assert_eq!(v["blocks"][1]["bars"], "1-8");
        let r = call(&mut s, 4, "tools/call", json!({ "name": "list_library", "arguments": { "kind": "routine" } }));
        assert!(text(&r).contains("Routines/Morning.md"));
    }

    #[test]
    fn paths_stay_inside_the_data_folder() {
        let (_d, mut s) = server();
        for p in ["../secret.md", "/etc/passwd.md", "Routines/../../x.md"] {
            let r = call(&mut s, 1, "tools/call", json!({ "name": "read_file", "arguments": { "path": p } }));
            assert_eq!(r["result"]["isError"], true, "{p}");
        }
    }
}
