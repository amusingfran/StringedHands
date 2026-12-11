//! LilyPond → `Song`, for the "Stringed Hands LilyPond Guitar Subset v1" (METHOD.md §2.1).
//!
//! No Scheme interpreter: the subset is deterministic. Top-level variables are expanded; inside
//! `\score` the `TabStaff` music is read once (else the first `Staff`, else the first music), so a
//! variable shown as staff + tab becomes one track. Pitches are absolute (Dutch names, `c'` = 60);
//! `\relative` and `\fixed` are accepted too. Strings come from `\1`..`\9` or, when missing, the
//! string that keeps the hand closest to the previous fret. Things outside the subset are skipped
//! with a warning; only broken syntax (unbalanced braces, bad durations) fails, with line and column.

use crate::model::*;
use crate::Error;
use std::collections::HashMap;

// MARK: Tokens

#[derive(Debug, Clone, PartialEq)]
enum T {
    /// `\name`, `\1`, `\^`, `\(`, `\\`.
    Cmd(String),
    /// Letters with octave marks glued on (`bes,`), or other bare words.
    Word(String),
    Num(u32),
    Str(String),
    /// `#...` Scheme value, raw.
    Scheme(String),
    Sym(&'static str),
}

#[derive(Debug, Clone)]
struct Tok {
    t: T,
    line: usize,
    col: usize,
}

fn err(line: usize, col: usize, msg: impl std::fmt::Display) -> Error {
    Error::Format(format!("line {line}, column {col}: {msg}"))
}

fn lex(src: &str) -> Result<Vec<Tok>, Error> {
    let c: Vec<char> = src.chars().collect();
    let mut out = Vec::new();
    let (mut i, mut line, mut col) = (0usize, 1usize, 1usize);
    macro_rules! adv {
        () => {{
            if c[i] == '\n' { line += 1; col = 1 } else { col += 1 }
            i += 1;
        }};
    }
    while i < c.len() {
        let ch = c[i];
        let (l0, c0) = (line, col);
        let push = |out: &mut Vec<Tok>, t: T| out.push(Tok { t, line: l0, col: c0 });
        if ch.is_whitespace() {
            adv!();
        } else if ch == '%' {
            if c.get(i + 1) == Some(&'{') {
                while i < c.len() && !(c[i] == '%' && c.get(i + 1) == Some(&'}')) { adv!(); }
                if i >= c.len() { return Err(err(l0, c0, "block comment %{ is never closed")); }
                adv!(); adv!();
            } else {
                while i < c.len() && c[i] != '\n' { adv!(); }
            }
        } else if ch == '"' {
            adv!();
            let mut s = String::new();
            while i < c.len() && c[i] != '"' {
                if c[i] == '\\' && i + 1 < c.len() { adv!(); }
                s.push(c[i]);
                adv!();
            }
            if i >= c.len() { return Err(err(l0, c0, "string is never closed")); }
            adv!();
            push(&mut out, T::Str(s));
        } else if ch == '#' {
            adv!();
            let mut s = String::new();
            if i < c.len() && c[i] == '\'' { s.push('\''); adv!(); }
            if i < c.len() && c[i] == '(' {
                let mut depth = 0i32;
                while i < c.len() {
                    if c[i] == '(' { depth += 1 } else if c[i] == ')' { depth -= 1 }
                    s.push(c[i]);
                    adv!();
                    if depth == 0 { break; }
                }
            } else if i < c.len() && c[i] == '"' {
                adv!();
                while i < c.len() && c[i] != '"' { s.push(c[i]); adv!(); }
                if i < c.len() { adv!(); }
            } else {
                while i < c.len() && !c[i].is_whitespace() && !matches!(c[i], '}' | '{' | ')') { s.push(c[i]); adv!(); }
            }
            push(&mut out, T::Scheme(s));
        } else if ch == '\\' {
            adv!();
            let mut s = String::new();
            if i < c.len() && c[i].is_ascii_alphabetic() {
                while i < c.len() && (c[i].is_ascii_alphanumeric() || (c[i] == '-' && c.get(i + 1).is_some_and(|n| n.is_ascii_alphabetic()))) {
                    s.push(c[i]);
                    adv!();
                }
            } else if i < c.len() && c[i].is_ascii_digit() {
                while i < c.len() && c[i].is_ascii_digit() { s.push(c[i]); adv!(); }
            } else if i < c.len() {
                s.push(c[i]);
                adv!();
            }
            push(&mut out, T::Cmd(s));
        } else if ch.is_ascii_alphabetic() {
            let mut s = String::new();
            while i < c.len() && c[i].is_ascii_alphabetic() {
                s.push(c[i]);
                adv!();
            }
            while i < c.len() && (c[i] == '\'' || c[i] == ',') && is_note_word(s.trim_end_matches(['\'', ','])) {
                s.push(c[i]);
                adv!();
            }
            push(&mut out, T::Word(s));
        } else if ch.is_ascii_digit() {
            let mut n = 0u32;
            while i < c.len() && c[i].is_ascii_digit() {
                n = n.saturating_mul(10).saturating_add(c[i].to_digit(10).unwrap());
                adv!();
            }
            push(&mut out, T::Num(n));
        } else {
            let two: String = c[i..(i + 2).min(c.len())].iter().collect();
            let sym: &'static str = match two.as_str() {
                "<<" => "<<",
                ">>" => ">>",
                _ => match ch {
                    '{' => "{", '}' => "}", '<' => "<", '>' => ">", '(' => "(", ')' => ")", '[' => "[", ']' => "]",
                    '~' => "~", '|' => "|", '=' => "=", '-' => "-", '^' => "^", '_' => "_", '.' => ".", '/' => "/",
                    ',' => ",", '*' => "*", '\'' => "'", '!' => "!", '?' => "?", ':' => ":", '+' => "+",
                    _ => "?",
                },
            };
            let n = sym.chars().count();
            for _ in 0..n { adv!(); }
            if sym == "?" && ch != '?' { continue; }
            push(&mut out, T::Sym(sym));
        }
    }
    Ok(out)
}

/// Dutch note name (with accidentals), `r`, `s`, `R` or `q`.
fn is_note_word(w: &str) -> bool {
    matches!(w, "r" | "s" | "R" | "q") || note_name(w).is_some()
}

/// Dutch note name → (letter index 0..6 from C, semitone alteration).
fn note_name(w: &str) -> Option<(i32, i32)> {
    let mut ch = w.chars();
    let l = ch.next()?;
    let idx = match l { 'c' => 0, 'd' => 1, 'e' => 2, 'f' => 3, 'g' => 4, 'a' => 5, 'b' => 6, _ => return None };
    let rest: &str = &w[1..];
    let alt = match rest {
        "" => 0,
        "is" => 1,
        "isis" => 2,
        "es" => -1,
        "eses" => -2,
        "s" if matches!(l, 'e' | 'a') => -1,
        "ses" if matches!(l, 'e' | 'a') => -2,
        _ => return None,
    };
    Some((idx, alt))
}

const LETTER_PC: [i32; 7] = [0, 2, 4, 5, 7, 9, 11];

fn octave_marks(w: &str) -> (String, i32) {
    let base: String = w.chars().filter(|c| *c != '\'' && *c != ',').collect();
    let oct = w.chars().map(|c| match c { '\'' => 1, ',' => -1, _ => 0 }).sum();
    (base, oct)
}

// MARK: Document

struct Doc {
    toks: Vec<Tok>,
    vars: HashMap<String, (usize, usize)>,
}

impl Doc {
    /// End (exclusive) of the expression starting at `i`: a braced block, a `<<>>`/`<>` group, or one token.
    fn expr_end(&self, i: usize) -> Result<usize, Error> {
        let Some(tok) = self.toks.get(i) else { return Ok(i) };
        let (open, close) = match &tok.t {
            T::Sym("{") => ("{", "}"),
            T::Sym("<<") => ("<<", ">>"),
            T::Sym("<") => ("<", ">"),
            _ => return Ok(i + 1),
        };
        let mut depth = 0i32;
        let mut j = i;
        while j < self.toks.len() {
            match &self.toks[j].t {
                T::Sym(s) if *s == open => depth += 1,
                T::Sym(s) if *s == close => {
                    depth -= 1;
                    if depth == 0 { return Ok(j + 1); }
                }
                _ => {}
            }
            j += 1;
        }
        Err(err(tok.line, tok.col, format!("'{open}' is never closed")))
    }
}

/// Header fields, the chosen music range and the string tuning.
pub fn parse(bytes: &[u8]) -> Result<Song, Error> {
    let text = String::from_utf8_lossy(bytes);
    let text = text.trim_start_matches('\u{feff}');
    let toks = lex(text)?;
    let mut doc = Doc { toks, vars: HashMap::new() };
    let mut header: HashMap<String, String> = HashMap::new();
    let mut warnings = Vec::new();
    let mut scores: Vec<(usize, usize)> = Vec::new();
    let mut bare: Vec<(usize, usize)> = Vec::new();

    let mut i = 0;
    while i < doc.toks.len() {
        let t = doc.toks[i].t.clone();
        match t {
            T::Cmd(ref c) if c == "version" || c == "language" || c == "include" => {
                if c == "include" { warnings.push("\\include is not followed".into()); }
                if c == "language" {
                    if let Some(T::Str(l)) = doc.toks.get(i + 1).map(|t| &t.t) {
                        if l != "nederlands" { warnings.push(format!("note names in '{l}' are read as Dutch")); }
                    }
                }
                i += 2;
            }
            T::Cmd(ref c) if c == "header" => {
                let end = doc.expr_end(i + 1)?;
                let mut j = i + 2;
                while j + 2 < end {
                    if let (T::Word(k), T::Sym("=")) = (&doc.toks[j].t, &doc.toks[j + 1].t) {
                        let v = match &doc.toks[j + 2].t {
                            T::Str(s) => Some(s.clone()),
                            T::Cmd(m) if m == "markup" => {
                                let e = doc.expr_end(j + 3)?;
                                let s: Vec<String> = doc.toks[j + 3..e].iter().filter_map(|t| if let T::Str(s) = &t.t { Some(s.clone()) } else { None }).collect();
                                Some(s.join(" "))
                            }
                            _ => None,
                        };
                        if let Some(v) = v { header.insert(k.clone(), v); }
                        j += 3;
                    } else {
                        j += 1;
                    }
                }
                i = end;
            }
            T::Cmd(ref c) if matches!(c.as_str(), "paper" | "layout" | "midi") => {
                i = doc.expr_end(i + 1)?;
            }
            T::Cmd(ref c) if c == "score" => {
                let end = doc.expr_end(i + 1)?;
                scores.push((i + 2, end - 1));
                i = end;
            }
            T::Word(ref name) if matches!(doc.toks.get(i + 1).map(|t| &t.t), Some(T::Sym("="))) => {
                // name = value; the value may be preceded by music functions (\relative c' { }).
                let mut j = i + 2;
                while let Some(T::Cmd(c)) = doc.toks.get(j).map(|t| &t.t) {
                    if matches!(c.as_str(), "relative" | "fixed" | "transpose") {
                        j += 1;
                        while matches!(doc.toks.get(j).map(|t| &t.t), Some(T::Word(_))) { j += 1; }
                    } else if c == "new" {
                        j += 2;
                    } else {
                        break;
                    }
                }
                let end = doc.expr_end(j)?;
                doc.vars.insert(name.clone(), (i + 2, end));
                i = end;
            }
            T::Sym("{") | T::Sym("<<") => {
                let end = doc.expr_end(i)?;
                bare.push((i, end));
                i = end;
            }
            T::Cmd(ref c) if matches!(c.as_str(), "new" | "relative" | "fixed") => {
                let mut j = i + 1;
                while j < doc.toks.len() && !matches!(doc.toks[j].t, T::Sym("{") | T::Sym("<<")) {
                    if doc.toks[j].t == T::Cmd("with".into()) { j = doc.expr_end(j + 1)?; } else { j += 1; }
                }
                let end = doc.expr_end(j)?;
                bare.push((i, end));
                i = end;
            }
            _ => i += 1,
        }
    }

    // The music to read.
    let music = scores
        .first()
        .and_then(|&(a, b)| find_staff(&doc, a, b, "TabStaff").or_else(|| find_staff(&doc, a, b, "Staff")).or(Some((a, b))))
        .or_else(|| bare.first().copied())
        .or_else(|| {
            let mut v: Vec<(usize, usize)> = doc.vars.values().copied().filter(|&(a, _)| matches!(doc.toks.get(a).map(|t| &t.t), Some(T::Sym("{")) | Some(T::Cmd(_)))).collect();
            v.sort_unstable();
            v.first().copied()
        })
        .ok_or_else(|| Error::Format("no music found (expected \\score or a { … } block)".into()))?;

    let tuning = find_tuning(&doc);
    let mut b = Builder::new(tuning, warnings);
    let mut st = State::default();
    b.music(&doc, music.0, music.1, &mut st, 0)?;
    b.finish(header)
}

/// `\new TabStaff … { music }` or `\new TabStaff \var` inside a score.
fn find_staff(doc: &Doc, a: usize, b: usize, kind: &str) -> Option<(usize, usize)> {
    let mut i = a;
    while i + 1 < b {
        if doc.toks[i].t == T::Cmd("new".into()) && doc.toks[i + 1].t == T::Word(kind.into()) {
            let mut j = i + 2;
            loop {
                match doc.toks.get(j).map(|t| &t.t) {
                    Some(T::Sym("=")) => j += 2,
                    Some(T::Cmd(c)) if c == "with" => j = doc.expr_end(j + 1).ok()?,
                    _ => break,
                }
            }
            let end = doc.expr_end(j).ok()?;
            return Some((j, end));
        }
        i += 1;
    }
    None
}

/// `\stringTuning <…>` anywhere, or a named Scheme tuning; standard six strings otherwise.
fn find_tuning(doc: &Doc) -> Vec<u8> {
    for (i, t) in doc.toks.iter().enumerate() {
        if t.t == T::Cmd("stringTuning".into()) && doc.toks.get(i + 1).map(|t| &t.t) == Some(&T::Sym("<")) {
            let mut pitches = Vec::new();
            let mut j = i + 2;
            while let Some(T::Word(w)) = doc.toks.get(j).map(|t| &t.t) {
                if let Some(p) = absolute_pitch(w) { pitches.push(p.clamp(0, 127) as u8); }
                j += 1;
            }
            if !pitches.is_empty() {
                pitches.sort_unstable();
                return pitches;
            }
        }
        if let T::Scheme(s) = &t.t {
            let named: Option<&[u8]> = match s.as_str() {
                "guitar-tuning" => Some(&[40, 45, 50, 55, 59, 64]),
                "guitar-seven-string-tuning" => Some(&[35, 40, 45, 50, 55, 59, 64]),
                "guitar-drop-d-tuning" => Some(&[38, 45, 50, 55, 59, 64]),
                "guitar-drop-c-tuning" => Some(&[36, 43, 48, 53, 57, 62]),
                "bass-tuning" => Some(&[28, 33, 38, 43]),
                _ => None,
            };
            if let Some(p) = named { return p.to_vec(); }
        }
    }
    vec![40, 45, 50, 55, 59, 64]
}

fn absolute_pitch(w: &str) -> Option<i32> {
    let (base, oct) = octave_marks(w);
    let (l, alt) = note_name(&base)?;
    Some(48 + LETTER_PC[l as usize] + alt + 12 * oct)
}

// MARK: Interpretation

#[derive(Clone, Copy)]
enum Mode {
    Absolute,
    /// Previous pitch as a diatonic step count (octave × 7 + letter).
    Relative(i32),
    Fixed(i32),
}

#[derive(Clone)]
struct State {
    dur: Duration,
    tuplet: (u32, u32),
    grace: bool,
    xnote: bool,
    palm: bool,
    harmonic: bool,
    mode: Mode,
}

impl Default for State {
    fn default() -> Self {
        State {
            dur: Duration { value: NoteValue::Quarter, dots: 0, tuplet: (1, 1) },
            tuplet: (1, 1),
            grace: false,
            xnote: false,
            palm: false,
            harmonic: false,
            mode: Mode::Absolute,
        }
    }
}

#[derive(Default)]
struct Pending {
    repeat_start: bool,
    section: Option<String>,
    alt_endings: Vec<u8>,
}

/// Where a note lives: (bar, beat, note).
type At = (usize, usize, usize);

struct Builder {
    tuning: Vec<u8>,
    warnings: Vec<String>,
    bars: Vec<MasterBar>,
    beats: Vec<Vec<Beat>>,
    time: (u8, u8),
    key: i8,
    pos: u32,
    pending: Pending,
    tempos: Vec<TempoChange>,
    prev_fret: i32,
    /// Notes whose `~` waits for the next beat: (string, midi).
    tie_from: Vec<(u8, i32)>,
    slur: bool,
    /// Last note of a `\^` bend chain: its position, the chain's anchor (string, fret, midi).
    bend: Option<(At, u8, u8, i32)>,
    last_chord: Vec<(i32, Option<u8>)>,
    marks: u8,
    partial: Option<u32>,
}

impl Builder {
    fn new(tuning: Vec<u8>, warnings: Vec<String>) -> Self {
        Builder {
            tuning,
            warnings,
            bars: Vec::new(),
            beats: Vec::new(),
            time: (4, 4),
            key: 0,
            pos: 0,
            pending: Pending::default(),
            tempos: Vec::new(),
            prev_fret: 0,
            tie_from: Vec::new(),
            slur: false,
            bend: None,
            last_chord: Vec::new(),
            marks: 0,
            partial: None,
        }
    }

    fn bar_ticks(&self) -> u32 {
        self.bars.last().map(|b| b.ticks()).unwrap_or_else(|| MasterBar { time_sig: self.time, ..Default::default() }.ticks())
    }

    /// The bar the next beat goes into (opens a new one when the current is full).
    fn ensure_bar(&mut self) {
        if self.bars.is_empty() || self.pos >= self.bar_ticks() {
            let p = std::mem::take(&mut self.pending);
            self.bars.push(MasterBar {
                time_sig: self.time,
                key: self.key,
                repeat_start: p.repeat_start,
                section: p.section,
                alt_endings: p.alt_endings,
                ..Default::default()
            });
            self.beats.push(Vec::new());
            self.pos = 0;
            if let Some(len) = self.partial.take() {
                // Pickup: fill the start of the first bar with rests so the bar stays whole.
                let gap = self.bar_ticks().saturating_sub(len);
                for d in split_ticks(gap) { self.beats.last_mut().unwrap().push(Beat { duration: d, notes: vec![], grace: false }); }
                self.pos = gap;
            }
        }
    }

    fn next_bar_index(&self) -> usize {
        if self.bars.is_empty() { 0 } else if self.pos >= self.bar_ticks() { self.bars.len() } else { self.bars.len() - 1 }
    }

    fn set_time(&mut self, t: (u8, u8)) {
        self.time = t;
        if !self.bars.is_empty() && self.pos == 0 && self.beats.last().is_some_and(|b| b.is_empty()) {
            self.bars.last_mut().unwrap().time_sig = t;
        }
    }

    fn set_key(&mut self, k: i8) {
        self.key = k;
        if !self.bars.is_empty() && self.pos == 0 && self.beats.last().is_some_and(|b| b.is_empty()) {
            self.bars.last_mut().unwrap().key = k;
        }
    }

    fn finish(mut self, header: HashMap<String, String>) -> Result<Song, Error> {
        if self.bars.is_empty() { return Err(Error::Format("the music has no notes or rests".into())); }
        if self.tempos.first().is_none_or(|t| t.bar != 0 || t.position > 0.0) {
            self.tempos.insert(0, TempoChange { bar: 0, position: 0.0, bpm: 120.0, linear: false });
        }
        let h = |k: &str| header.get(k).cloned().unwrap_or_default();
        let mut title = h("title");
        if title.is_empty() { title = h("piece"); }
        let track = Track {
            name: if h("instrument").is_empty() { "Guitar".into() } else { h("instrument") },
            instrument: "Guitar".into(),
            short_name: "Gtr".into(),
            tuning: self.tuning.clone(),
            capo: 0,
            transpose: -12,
            program: 27,
            channel: 0,
            percussion: false,
            bars: self.beats.into_iter().map(|beats| Bar { voices: vec![Voice { beats }] }).collect(),
        };
        Ok(Song {
            meta: Meta {
                title,
                artist: { let c = h("composer"); if c.is_empty() { h("arranger") } else { c } },
                album: h("subtitle"),
                tabber: h("arranger"),
            },
            tracks: vec![track],
            master_bars: self.bars,
            tempos: self.tempos,
            warnings: self.warnings,
        })
    }

    // MARK: Music

    /// Reads tokens `a..b` as a sequence of music events.
    fn music(&mut self, doc: &Doc, a: usize, b: usize, st: &mut State, depth: u32) -> Result<(), Error> {
        if depth > 64 { return Err(Error::Format("music nests too deep (a variable refers to itself?)".into())); }
        let mut i = a;
        while i < b {
            i = self.event(doc, i, b, st, depth)?;
        }
        Ok(())
    }

    /// One event at `i`; returns the index after it.
    fn event(&mut self, doc: &Doc, i: usize, b: usize, st: &mut State, depth: u32) -> Result<usize, Error> {
        let tok = &doc.toks[i];
        let (line, col) = (tok.line, tok.col);
        match &tok.t {
            T::Sym("{") => {
                let end = doc.expr_end(i)?;
                self.music(doc, i + 1, end - 1, st, depth + 1)?;
                Ok(end)
            }
            T::Sym("<<") => {
                // Simultaneous music: the first voice only (`\\` or a second block starts another).
                let end = doc.expr_end(i)?;
                let mut j = i + 1;
                let mut blocks = 0;
                while j < end - 1 {
                    let t = &doc.toks[j].t;
                    let is_block = matches!(t, T::Sym("{") | T::Sym("<<")) || matches!(t, T::Cmd(c) if doc.vars.contains_key(c));
                    if *t == T::Cmd("\\".into()) { break; }
                    if blocks > 0 && (is_block || *t == T::Cmd("new".into())) {
                        self.warn_once("only the first voice of << … >> is read");
                        break;
                    }
                    j = self.event(doc, j, end - 1, st, depth + 1)?;
                    if is_block { blocks += 1; }
                }
                Ok(end)
            }
            T::Sym("<") => {
                let end = doc.expr_end(i)?;
                let mut chord: Vec<(i32, Option<u8>, NoteFx)> = Vec::new();
                let mut j = i + 1;
                // Relative mode: each chord note is relative to the one before; the chord's first note
                // is the reference for what follows.
                let mut chord_mode = st.mode;
                let mut after = st.mode;
                while j < end - 1 {
                    if let T::Word(w) = &doc.toks[j].t {
                        let Some(m) = self.pitch(w, &mut chord_mode, line, col)? else {
                            return Err(err(doc.toks[j].line, doc.toks[j].col, format!("'{w}' is not a note name")));
                        };
                        if chord.is_empty() { after = chord_mode; }
                        let mut fx = NoteFx::default();
                        j = self.note_post(doc, j + 1, end - 1, &mut fx);
                        chord.push((m, fx.string, fx));
                    } else {
                        j += 1;
                    }
                }
                st.mode = after;
                let (dur, k) = self.duration(doc, end, b, st)?;
                let mut fx = NoteFx::default();
                let k = self.note_post(doc, k, b, &mut fx);
                self.last_chord = chord.iter().map(|c| (c.0, c.1)).collect();
                self.emit(chord, fx, dur, st, line, col);
                Ok(k)
            }
            T::Word(w) => {
                let w = w.clone();
                if w == "q" {
                    let chord: Vec<(i32, Option<u8>, NoteFx)> = self.last_chord.iter().map(|&(m, s)| (m, s, NoteFx { string: s, ..Default::default() })).collect();
                    let (dur, k) = self.duration(doc, i + 1, b, st)?;
                    let mut fx = NoteFx::default();
                    let k = self.note_post(doc, k, b, &mut fx);
                    self.emit(chord, fx, dur, st, line, col);
                    return Ok(k);
                }
                if matches!(w.as_str(), "r" | "s" | "R") {
                    let (dur, mut k) = self.duration(doc, i + 1, b, st)?;
                    let mut times = 1u32;
                    if doc.toks.get(k).map(|t| &t.t) == Some(&T::Sym("*")) {
                        if let Some(T::Num(n)) = doc.toks.get(k + 1).map(|t| &t.t) {
                            times = *n;
                            k += 2;
                            if doc.toks.get(k).map(|t| &t.t) == Some(&T::Sym("/")) {
                                if let Some(T::Num(d)) = doc.toks.get(k + 1).map(|t| &t.t) { times /= (*d).max(1); k += 2; }
                            }
                        }
                    }
                    let mut fx = NoteFx::default();
                    let k = self.note_post(doc, k, b, &mut fx);
                    for _ in 0..times.max(1) { self.emit(vec![], NoteFx::default(), dur, st, line, col); }
                    return Ok(k);
                }
                let mut mode = st.mode;
                let Some(m) = self.pitch(&w, &mut mode, line, col)? else {
                    self.warnings.push(format!("line {line}: '{w}' skipped (not a note name)"));
                    return Ok(i + 1);
                };
                st.mode = mode;
                let (dur, k) = self.duration(doc, i + 1, b, st)?;
                let mut fx = NoteFx::default();
                let k = self.note_post(doc, k, b, &mut fx);
                self.last_chord = vec![(m, fx.string)];
                let note_fx = NoteFx { string: fx.string, ..Default::default() };
                self.emit(vec![(m, fx.string, note_fx)], fx, dur, st, line, col);
                Ok(k)
            }
            T::Sym("|") => {
                let bt = self.bar_ticks();
                if !self.bars.is_empty() && self.pos != 0 && self.pos != bt {
                    self.warnings.push(format!("line {line}: bar check failed in bar {} ({} of {} ticks)", self.bars.len(), self.pos, bt));
                }
                Ok(i + 1)
            }
            T::Cmd(c) => self.command(doc, i, b, c.clone(), st, depth),
            T::Sym("~") => {
                // A tie after a chord written as `<…>4 ~`: already handled in note_post; stray one here.
                Ok(i + 1)
            }
            _ => Ok(i + 1),
        }
    }

    fn warn_once(&mut self, m: &str) {
        if !self.warnings.iter().any(|w| w == m) { self.warnings.push(m.into()); }
    }

    /// MIDI pitch of a note word in the current mode (updates a relative reference).
    fn pitch(&mut self, w: &str, mode: &mut Mode, _line: usize, _col: usize) -> Result<Option<i32>, Error> {
        let (base, oct) = octave_marks(w);
        let Some((l, alt)) = note_name(&base) else { return Ok(None) };
        Ok(Some(match *mode {
            Mode::Absolute => 48 + LETTER_PC[l as usize] + alt + 12 * oct,
            Mode::Fixed(o) => 48 + LETTER_PC[l as usize] + alt + 12 * (oct + o),
            Mode::Relative(prev_step) => {
                // The octave that puts the letter within a fourth of the previous note.
                let prev_oct = prev_step.div_euclid(7);
                let mut best = prev_oct * 7 + l;
                for cand in [(prev_oct - 1) * 7 + l, prev_oct * 7 + l, (prev_oct + 1) * 7 + l] {
                    if (cand - prev_step).abs() < (best - prev_step).abs() { best = cand; }
                }
                let step = best + 7 * oct;
                let m = 12 * step.div_euclid(7) + LETTER_PC[step.rem_euclid(7) as usize] + alt;
                *mode = Mode::Relative(step);
                m
            }
        }))
    }

    /// Optional duration (number, dots); inherits the previous one.
    fn duration(&mut self, doc: &Doc, mut k: usize, b: usize, st: &mut State) -> Result<(Duration, usize), Error> {
        if k < b {
            if let T::Num(n) = doc.toks[k].t {
                let value = match n {
                    1 => NoteValue::Whole, 2 => NoteValue::Half, 4 => NoteValue::Quarter, 8 => NoteValue::Eighth,
                    16 => NoteValue::N16, 32 => NoteValue::N32, 64 => NoteValue::N64, 128 => NoteValue::N128,
                    _ => return Err(err(doc.toks[k].line, doc.toks[k].col, format!("{n} is not a duration (1, 2, 4, 8, 16, 32, 64)"))),
                };
                k += 1;
                let mut dots = 0;
                while k < b && doc.toks[k].t == T::Sym(".") { dots += 1; k += 1; }
                st.dur = Duration { value, dots, tuplet: (1, 1) };
            }
        }
        let (n, d) = st.tuplet;
        Ok((Duration { tuplet: (n.min(255) as u8, d.min(255) as u8), ..st.dur }, k))
    }

    /// Post-events after a note or chord: string number, tie, slur, slide, bend, articulations.
    fn note_post(&mut self, doc: &Doc, mut k: usize, b: usize, fx: &mut NoteFx) -> usize {
        while k < b {
            match &doc.toks[k].t {
                T::Cmd(c) if c.chars().all(|x| x.is_ascii_digit()) && !c.is_empty() => {
                    fx.string = c.parse().ok();
                    k += 1;
                }
                T::Sym("~") => { fx.tie = true; k += 1; }
                T::Sym("(") => { fx.slur_start = true; k += 1; }
                T::Sym(")") => { fx.slur_end = true; k += 1; }
                T::Sym("[") | T::Sym("]") | T::Sym("!") | T::Sym("?") => k += 1,
                T::Cmd(c) if c == "(" || c == ")" || c == "!" || c == "<" || c == ">" => k += 1,
                T::Cmd(c) if c == "glissando" => { fx.slide = true; k += 1; }
                T::Cmd(c) if c == "^" => { fx.bend = true; k += 1; }
                T::Cmd(c) if c == "harmonic" => { fx.harmonic = true; k += 1; }
                T::Cmd(c) if c == "prall" || c == "trill" || c == "startTrillSpan" => { fx.vibrato = true; k += 1; }
                T::Cmd(c) if c == "accent" || c == "marcato" => { fx.accent = true; k += 1; }
                T::Cmd(c) if c == "letRing" => { fx.let_ring = true; k += 1; }
                T::Cmd(c) if matches!(c.as_str(), "staccato" | "tenuto" | "downbow" | "upbow" | "fermata" | "stopTrillSpan" | "f" | "ff" | "fff" | "p" | "pp" | "ppp" | "mf" | "mp" | "sf" | "sfz" | "fp" | "cresc" | "decresc" | "dim" | "laissezVibrer" | "rightHandFinger") => {
                    k += 1;
                    if c == "rightHandFinger" { k += 1; }
                }
                T::Sym("-") | T::Sym("^") | T::Sym("_") => {
                    k += 1;
                    match doc.toks.get(k).map(|t| &t.t) {
                        Some(T::Sym(">")) => { fx.accent = true; k += 1; }
                        Some(T::Sym(".")) | Some(T::Sym("-")) | Some(T::Sym("_")) | Some(T::Sym("!")) | Some(T::Sym("+")) | Some(T::Sym("^")) | Some(T::Num(_)) => k += 1,
                        Some(T::Str(s)) => { self.markup_text(s, fx); k += 1; }
                        Some(T::Cmd(c)) if c == "markup" => {
                            let mut j = k + 1;
                            // \markup \bold "T" or \markup { … }
                            while let Some(T::Cmd(_)) = doc.toks.get(j).map(|t| &t.t) { j += 1; }
                            let end = doc.expr_end(j).unwrap_or(j + 1).min(b);
                            let bold = doc.toks[k + 1..end].iter().any(|t| t.t == T::Cmd("bold".into()));
                            for t in &doc.toks[k + 1..end] {
                                if let T::Str(s) = &t.t {
                                    if bold && s.trim() == "T" { fx.tapped = true; }
                                    self.markup_text(s, fx);
                                }
                            }
                            k = end;
                        }
                        Some(T::Cmd(c)) if c == "accent" || c == "marcato" => { fx.accent = true; k += 1; }
                        Some(T::Cmd(_)) => k += 1,
                        _ => {}
                    }
                }
                _ => break,
            }
        }
        k
    }

    fn markup_text(&self, s: &str, fx: &mut NoteFx) {
        let l = s.to_lowercase();
        if l.contains("let ring") { fx.let_ring = true; }
        if l.contains("p.m.") || l == "pm" { fx.palm = true; }
    }

    /// Writes one beat (rest when `notes` is empty) with the effects that apply to all of it.
    fn emit(&mut self, notes: Vec<(i32, Option<u8>, NoteFx)>, all: NoteFx, dur: Duration, st: &State, line: usize, col: usize) {
        self.ensure_bar();
        let bar = self.bars.len() - 1;
        let beat_idx = self.beats[bar].len();
        let s_count = self.tuning.len() as u8;

        // Strings: explicit `\N`, tie or bend continuation, then the nearest free string.
        let mut used: Vec<u8> = Vec::new();
        let mut out: Vec<(Note, i32)> = Vec::new();
        let ties = std::mem::take(&mut self.tie_from);
        let mut order: Vec<usize> = (0..notes.len()).collect();
        order.sort_by_key(|&n| (notes[n].1.is_none(), notes[n].0));
        let mut placed: Vec<Option<(Note, i32)>> = vec![None; notes.len()];
        for n in order {
            let (midi, string, fx) = &notes[n];
            let mut gs: Option<u8> = None;
            if let Some(ls) = string.or(all.string.filter(|_| notes.len() == 1)) {
                if ls >= 1 && ls <= s_count {
                    let g = s_count - ls;
                    let fret = midi - self.tuning[g as usize] as i32;
                    if (0..=30).contains(&fret) { gs = Some(g); } else {
                        self.warnings.push(format!("line {line}, column {col}: string {ls} cannot play this note; another string was chosen"));
                    }
                } else {
                    self.warnings.push(format!("line {line}, column {col}: there is no string {ls}"));
                }
            }
            let tied = ties.iter().find(|(_, m)| m == midi).map(|(s, _)| *s);
            if gs.is_none() { gs = tied; }
            if gs.is_none() {
                gs = (0..s_count)
                    .filter(|g| !used.contains(g))
                    .filter(|&g| (0..=24).contains(&(midi - self.tuning[g as usize] as i32)))
                    .min_by_key(|&g| ((midi - self.tuning[g as usize] as i32) - self.prev_fret).abs() * 2 + (g as i32 % 2));
            }
            let Some(g) = gs else {
                self.warnings.push(format!("line {line}, column {col}: a note is out of the instrument's range and was skipped"));
                continue;
            };
            used.push(g);
            let fret = (midi - self.tuning[g as usize] as i32).max(0) as u8;
            let e = NoteEffects {
                hammer_origin: false,
                hammer_destination: false,
                slide: if fx.slide || (notes.len() == 1 && all.slide) { 1 } else { 0 },
                bend: None,
                palm_mute: st.palm || fx.palm || all.palm,
                dead: st.xnote,
                let_ring: fx.let_ring || all.let_ring,
                vibrato: fx.vibrato || all.vibrato,
                harmonic: st.harmonic || fx.harmonic || all.harmonic,
                tapped: fx.tapped || all.tapped,
                accent: fx.accent || all.accent,
            };
            placed[n] = Some((Note { string: g, fret, tie_destination: tied == Some(g), effects: e, ..Default::default() }, *midi));
        }
        out.extend(placed.into_iter().flatten());

        // Slurs on fretted notes are hammer-ons / pull-offs.
        if !out.is_empty() {
            let starts = all.slur_start || notes.iter().any(|n| n.2.slur_start);
            let ends = all.slur_end || notes.iter().any(|n| n.2.slur_end);
            for (n, _) in out.iter_mut() {
                if self.slur { n.effects.hammer_destination = true; }
                if starts || (self.slur && !ends) { n.effects.hammer_origin = true; }
            }
            if starts { self.slur = true; }
            if ends { self.slur = false; }
        }

        // Bend chains: n1\^ n2 — the second note is the bent pitch of the first, not a new attack.
        let continues = self.bend.take();
        if let (Some((at, string, fret, anchor)), Some(first)) = (continues, out.first_mut()) {
            let off = (first.1 - anchor) as f32;
            if let Some(prev) = self.beats[at.0].get_mut(at.1).and_then(|b| b.notes.get_mut(at.2)) {
                let o = prev.effects.bend.map(|b| b.origin).unwrap_or(0.0);
                prev.effects.bend = Some(Bend { origin: o, middle: off, destination: off });
            }
            first.0.string = string;
            first.0.fret = fret;
            first.0.tie_destination = true;
            first.0.effects.bend = Some(Bend { origin: off, middle: off, destination: off });
        }
        if all.bend || notes.iter().any(|n| n.2.bend) {
            if let Some(f) = out.first() {
                let anchor = match continues { Some((_, _, _, a)) => a, None => f.1 };
                let (s, fr) = match continues { Some((_, s, fr, _)) => (s, fr), None => (f.0.string, f.0.fret) };
                self.bend = Some(((bar, beat_idx, 0), s, fr, anchor));
            }
        }

        // Ties carry to the next beat.
        if all.tie || notes.iter().any(|n| n.2.tie) {
            self.tie_from = out.iter().map(|(n, m)| (n.string, *m)).collect();
        }
        if let Some(f) = out.iter().map(|(n, _)| n.fret).filter(|f| *f > 0).max() { self.prev_fret = f as i32; }

        let grace = st.grace;
        self.beats[bar].push(Beat { duration: dur, notes: out.into_iter().map(|(n, _)| n).collect(), grace });
        if !grace { self.pos += dur.ticks(); }
    }

    // MARK: Commands

    fn command(&mut self, doc: &Doc, i: usize, b: usize, c: String, st: &mut State, depth: u32) -> Result<usize, Error> {
        let tok = &doc.toks[i];
        let (line, col) = (tok.line, tok.col);
        let next = |k: usize| doc.toks.get(k).map(|t| &t.t);
        match c.as_str() {
            "time" => {
                let mut k = i + 1;
                // \time 2,2,3 7/8: skip the beat structure.
                while let (Some(T::Num(_)), Some(T::Sym(","))) = (next(k), next(k + 1)) { k += 2; }
                if let (Some(T::Num(_)), Some(T::Num(_))) = (next(k), next(k + 1)) { k += 1; }
                if let (Some(T::Num(n)), Some(T::Sym("/")), Some(T::Num(d))) = (next(k), next(k + 1), next(k + 2)) {
                    self.set_time(((*n).min(255) as u8, (*d).min(255) as u8));
                    return Ok(k + 3);
                }
                Err(err(line, col, "\\time needs a fraction like 7/8"))
            }
            "key" => {
                if let (Some(T::Word(p)), Some(T::Cmd(mode))) = (next(i + 1), next(i + 2)) {
                    let k = key_signature(p, mode).unwrap_or_else(|| {
                        self.warnings.push(format!("line {line}: key {p} \\{mode} not understood; no key signature"));
                        0
                    });
                    self.set_key(k);
                    return Ok(i + 3);
                }
                Ok(i + 1)
            }
            "tempo" => {
                let mut k = i + 1;
                if let Some(T::Str(_)) = next(k) { k += 1; }
                if let Some(T::Cmd(m)) = next(k) {
                    if m == "markup" { k = doc.expr_end(k + 1)?; }
                }
                if let (Some(T::Num(unit)), _) = (next(k), next(k + 1)) {
                    let unit = *unit;
                    k += 1;
                    let mut dots = 0;
                    while next(k) == Some(&T::Sym(".")) { dots += 1; k += 1; }
                    if next(k) == Some(&T::Sym("=")) {
                        if let Some(T::Num(bpm)) = next(k + 1) {
                            let mut q = 4.0 / unit.max(1) as f64;
                            if dots == 1 { q *= 1.5 } else if dots >= 2 { q *= 1.75 }
                            let bar = self.next_bar_index();
                            let position = if self.bars.is_empty() || self.pos >= self.bar_ticks() { 0.0 } else { self.pos as f64 / self.bar_ticks() as f64 };
                            self.tempos.retain(|t| !(t.bar == bar && t.position == position));
                            self.tempos.push(TempoChange { bar, position, bpm: *bpm as f64 * q, linear: false });
                            k += 2;
                            // "\tempo 4 = 100-120": a range; keep the first number.
                            if next(k) == Some(&T::Sym("-")) { k += 2; }
                        }
                    }
                }
                Ok(k)
            }
            "partial" => {
                let mut tmp = st.clone();
                let (d, k) = self.duration(doc, i + 1, b, &mut tmp)?;
                if self.bars.is_empty() { self.partial = Some(d.ticks()); }
                Ok(k)
            }
            "mark" => {
                let mut k = i + 1;
                let mut text: Option<String> = None;
                match next(k) {
                    Some(T::Cmd(m)) if m == "default" => { k += 1; }
                    Some(T::Str(s)) => { text = Some(s.clone()); k += 1; }
                    Some(T::Cmd(m)) if m == "markup" => {
                        let mut j = k + 1;
                        while let Some(T::Cmd(_)) = next(j) { j += 1; }
                        let end = doc.expr_end(j)?;
                        let s: Vec<String> = doc.toks[k + 1..end].iter().filter_map(|t| if let T::Str(s) = &t.t { Some(s.clone()) } else if let T::Word(w) = &t.t { Some(w.clone()) } else { None }).collect();
                        if !s.is_empty() { text = Some(s.join(" ")); }
                        k = end;
                    }
                    Some(T::Scheme(_)) => k += 1,
                    _ => {}
                }
                self.marks += 1;
                let label = text.unwrap_or_else(|| ((b'A' + (self.marks - 1) % 26) as char).to_string());
                if !self.bars.is_empty() && self.pos == 0 && self.beats.last().is_some_and(|b| b.is_empty()) {
                    self.bars.last_mut().unwrap().section = Some(label);
                } else {
                    self.pending.section = Some(label);
                }
                Ok(k)
            }
            "bar" => {
                if let Some(T::Str(s)) = next(i + 1) {
                    if s.starts_with(".|:") || s.starts_with("[|:") { self.pending.repeat_start = true; }
                    if s.starts_with(":|") || s.contains(":..:") || s.contains(":|.|:") {
                        if let Some(m) = self.bars.last_mut() { m.repeat_end = Some(2); }
                        if s.contains("|:") { self.pending.repeat_start = true; }
                    }
                    return Ok(i + 2);
                }
                Ok(i + 1)
            }
            "repeat" => {
                let kind = match next(i + 1) { Some(T::Word(w)) => w.clone(), _ => String::new() };
                let times = match next(i + 2) { Some(T::Num(n)) => *n, _ => 2 };
                let body_at = i + 3;
                let body_end = doc.expr_end(body_at)?;
                if kind == "volta" {
                    self.pending.repeat_start = true;
                    if let Some(last) = self.bars.last_mut() {
                        if self.pos == 0 && self.beats.last().is_some_and(|b| b.is_empty()) { last.repeat_start = true; self.pending.repeat_start = false; }
                    }
                    self.event(doc, body_at, body_end, st, depth + 1)?;
                    let mut k = body_end;
                    if next(k) == Some(&T::Cmd("alternative".into())) {
                        let alt_end = doc.expr_end(k + 1)?;
                        // Each alternative is one { } inside the braces.
                        let mut alts = Vec::new();
                        let mut j = k + 2;
                        while j < alt_end - 1 {
                            let e = doc.expr_end(j)?;
                            alts.push((j, e));
                            j = e;
                        }
                        let n = alts.len() as u32;
                        for (ai, (s, e)) in alts.iter().enumerate() {
                            let endings: Vec<u8> = if ai == 0 { (1..=times.saturating_sub(n) + 1).map(|x| x as u8).collect() } else { vec![(times.saturating_sub(n) + 1 + ai as u32) as u8] };
                            self.pending.alt_endings = endings.clone();
                            let first_bar = self.bars.len();
                            self.event(doc, *s, *e, st, depth + 1)?;
                            for bi in first_bar..self.bars.len() {
                                if self.bars[bi].alt_endings.is_empty() { self.bars[bi].alt_endings = endings.clone(); }
                            }
                            if ai + 1 < alts.len() {
                                if let Some(m) = self.bars.last_mut() { m.repeat_end = Some(times.clamp(2, 255) as u8); }
                            }
                        }
                        k = alt_end;
                    } else if let Some(m) = self.bars.last_mut() {
                        m.repeat_end = Some(times.clamp(2, 255) as u8);
                    }
                    Ok(k)
                } else {
                    // unfold / percent / tremolo: written out.
                    for _ in 0..times.max(1) { self.event(doc, body_at, body_end, st, depth + 1)?; }
                    Ok(body_end)
                }
            }
            "alternative" => Ok(doc.expr_end(i + 1)?),
            "tuplet" | "times" => {
                let (Some(T::Num(a)), Some(T::Sym("/")), Some(T::Num(d))) = (next(i + 1), next(i + 2), next(i + 3)) else {
                    return Err(err(line, col, format!("\\{c} needs a fraction like 3/2")));
                };
                let (n, den) = if c == "tuplet" { (*a, *d) } else { (*d, *a) };
                let mut k = i + 4;
                if let Some(T::Num(_)) = next(k) { k += 1; while next(k) == Some(&T::Sym(".")) { k += 1; } }
                let end = doc.expr_end(k)?;
                let saved = st.tuplet;
                st.tuplet = (saved.0 * n, saved.1 * den);
                self.event(doc, k, end, st, depth + 1)?;
                st.tuplet = saved;
                Ok(end)
            }
            "grace" | "acciaccatura" | "appoggiatura" | "slashedGrace" => {
                let end = doc.expr_end(i + 1)?;
                let saved = st.grace;
                st.grace = true;
                let r = self.event(doc, i + 1, b, st, depth + 1);
                st.grace = saved;
                r.map(|k| k.max(end))
            }
            "afterGrace" => {
                let k = self.event(doc, i + 1, b, st, depth + 1)?;
                let saved = st.grace;
                st.grace = true;
                let r = self.event(doc, k, b, st, depth + 1);
                st.grace = saved;
                r
            }
            "xNote" | "deadNote" | "palmMute" | "harmonicNote" => {
                let saved = st.clone();
                match c.as_str() {
                    "palmMute" => st.palm = true,
                    "harmonicNote" => st.harmonic = true,
                    _ => st.xnote = true,
                }
                let r = self.event(doc, i + 1, b, st, depth + 1);
                st.xnote = saved.xnote;
                st.palm = saved.palm;
                st.harmonic = saved.harmonic;
                r
            }
            "xNotesOn" | "deadNotesOn" => { st.xnote = true; Ok(i + 1) }
            "xNotesOff" | "deadNotesOff" => { st.xnote = false; Ok(i + 1) }
            "palmMuteOn" => { st.palm = true; Ok(i + 1) }
            "palmMuteOff" => { st.palm = false; Ok(i + 1) }
            "harmonicsOn" => { st.harmonic = true; Ok(i + 1) }
            "harmonicsOff" => { st.harmonic = false; Ok(i + 1) }
            "relative" | "fixed" => {
                let mut k = i + 1;
                let mut reference = 60;
                if let Some(T::Word(w)) = next(k) {
                    if let Some(p) = absolute_pitch(w) { reference = p; k += 1; }
                }
                let saved = st.mode;
                st.mode = if c == "relative" {
                    let (base, oct) = octave_marks(match next(i + 1) { Some(T::Word(w)) => w, _ => "c'" });
                    let l = note_name(&base).map(|x| x.0).unwrap_or(0);
                    Mode::Relative((4 + oct) * 7 + l)
                } else {
                    Mode::Fixed((reference - 48).div_euclid(12))
                };
                let end = doc.expr_end(k)?;
                self.event(doc, k, end, st, depth + 1)?;
                st.mode = saved;
                Ok(end)
            }
            "transpose" => {
                self.warn_once("\\transpose is not applied");
                Ok(i + 3)
            }
            "new" | "context" => {
                let mut k = i + 2;
                loop {
                    match next(k) {
                        Some(T::Sym("=")) => k += 2,
                        Some(T::Cmd(w)) if w == "with" => k = doc.expr_end(k + 1)?,
                        _ => break,
                    }
                }
                Ok(k)
            }
            "set" | "override" | "unset" | "revert" | "tweak" => {
                // Property path (`Staff.TimeSignature`, old `#'prop`), then `= value` or, for \tweak, one value.
                let mut k = i + 1;
                while matches!(next(k), Some(T::Word(_)) | Some(T::Sym("."))) || (matches!(next(k), Some(T::Scheme(_))) && next(k + 1) == Some(&T::Sym("="))) {
                    k += 1;
                }
                if c == "tweak" { return Ok(k + 1); }
                if next(k) == Some(&T::Sym("=")) {
                    k += 1;
                    match next(k) {
                        Some(T::Cmd(f)) if f == "stringTuning" || f == "markup" => k = doc.expr_end(k + 1)?,
                        Some(T::Num(_)) => { k += 1; while matches!(next(k), Some(T::Sym(",")) | Some(T::Num(_))) { k += 1; } }
                        Some(_) => k += 1,
                        None => {}
                    }
                }
                Ok(k)
            }
            "once" | "temporary" => Ok(i + 1),
            "omit" | "hide" | "undo" => {
                let mut k = i + 1;
                while matches!(next(k), Some(T::Word(_)) | Some(T::Sym("."))) { k += 1; }
                Ok(k)
            }
            "clef" => Ok(i + 2),
            "stringTuning" => Ok(doc.expr_end(i + 1)?),
            "skip" => {
                let (dur, k) = self.duration(doc, i + 1, b, st)?;
                self.emit(vec![], NoteFx::default(), dur, st, line, col);
                Ok(k)
            }
            "markup" => {
                let mut j = i + 1;
                while let Some(T::Cmd(_)) = next(j) { j += 1; }
                Ok(doc.expr_end(j)?)
            }
            "\\" => Ok(i + 1),
            _ => {
                if let Some(&(a, e)) = doc.vars.get(&c) {
                    self.music(doc, a, e, st, depth + 1)?;
                } else if !IGNORED.contains(&c.as_str()) {
                    self.warn_once(&format!("\\{c} is not part of the subset and was ignored"));
                }
                Ok(i + 1)
            }
        }
    }
}

/// Commands without arguments that change only engraving.
const IGNORED: &[&str] = &[
    "break", "pageBreak", "noBreak", "autoBeamOff", "autoBeamOn", "voiceOne", "voiceTwo", "voiceThree", "voiceFour",
    "oneVoice", "stemUp", "stemDown", "stemNeutral", "tabFullNotation", "numericTimeSignature", "defaultTimeSignature",
    "textLengthOn", "textLengthOff", "sustainOn", "sustainOff", "arpeggio", "breathe", "cadenzaOn", "cadenzaOff",
    "startGroup", "stopGroup", "noBeam", "tieUp", "tieDown", "slurUp", "slurDown", "dynamicUp", "dynamicDown",
    "mergeDifferentlyDottedOn", "shiftOn", "shiftOff", "ottava", "major", "minor", "default", "fine", "segno", "coda",
    "accent", "staccato", "tenuto", "f", "ff", "p", "pp", "mf", "mp", "sf", "glissando", "harmonic", "prall", "trill",
    "letRing", "upbow", "downbow", "fermata", "with", "lyricmode", "addlyrics", "unfoldRepeats",
];

#[derive(Debug, Clone, Copy, Default)]
struct NoteFx {
    string: Option<u8>,
    tie: bool,
    slur_start: bool,
    slur_end: bool,
    slide: bool,
    bend: bool,
    harmonic: bool,
    vibrato: bool,
    accent: bool,
    let_ring: bool,
    tapped: bool,
    palm: bool,
}

/// Accidentals of `\key <pitch> \<mode>`: + sharps, − flats.
fn key_signature(pitch: &str, mode: &str) -> Option<i8> {
    let (l, alt) = note_name(pitch)?;
    let offset = match mode {
        "major" | "ionian" => 0, "dorian" => 2, "phrygian" => 4, "lydian" => 5,
        "mixolydian" => 7, "minor" | "aeolian" => 9, "locrian" => 11, _ => return None,
    };
    // Letter of the relative major and its pitch class; the spelling decides sharps vs flats.
    let degree = match mode { "dorian" => 1, "phrygian" => 2, "lydian" => 3, "mixolydian" => 4, "minor" | "aeolian" => 5, "locrian" => 6, _ => 0 };
    let major_letter = (l - degree).rem_euclid(7);
    let pc = (LETTER_PC[l as usize] + alt - offset).rem_euclid(12);
    let natural = LETTER_PC[major_letter as usize];
    let major_alt = ((pc - natural + 6).rem_euclid(12)) - 6;
    // Sharps of naturals: C0 G1 D2 A3 E4 B5 F-1; each sharp on the tonic adds 7.
    let base = match major_letter { 0 => 0, 1 => 2, 2 => 4, 3 => -1, 4 => 1, 5 => 3, _ => 5 };
    let n = base + 7 * major_alt;
    (-7..=7).contains(&n).then_some(n as i8)
}

/// Rests that fill `ticks` (largest values first).
fn split_ticks(mut ticks: u32) -> Vec<Duration> {
    let values = [NoteValue::Whole, NoteValue::Half, NoteValue::Quarter, NoteValue::Eighth, NoteValue::N16, NoteValue::N32, NoteValue::N64];
    let mut out = Vec::new();
    for v in values {
        while ticks >= v.ticks() {
            out.push(Duration { value: v, dots: 0, tuplet: (1, 1) });
            ticks -= v.ticks();
        }
    }
    out
}

/// `title` from the `\header`, for indexes that only need the name (no music is read).
pub fn title(bytes: &[u8]) -> Option<String> {
    let text = String::from_utf8_lossy(bytes);
    let toks = lex(&text).ok()?;
    let h = toks.iter().position(|t| t.t == T::Cmd("header".into()))?;
    let mut depth = 0;
    for w in toks[h + 1..].windows(3) {
        match &w[0].t {
            T::Sym("{") => depth += 1,
            T::Sym("}") => { depth -= 1; if depth <= 0 { break; } }
            T::Word(k) if k == "title" && w[1].t == T::Sym("=") => {
                if let T::Str(s) = &w[2].t { return Some(s.clone()).filter(|s| !s.trim().is_empty()); }
            }
            _ => {}
        }
    }
    None
}

/// Text that looks like LilyPond: `\version`, `\header`, `\score`, `\new`, `\relative` or `name = {`,
/// after a BOM, blank lines and `%` comments.
pub fn sniff(bytes: &[u8]) -> bool {
    let s = String::from_utf8_lossy(&bytes[..bytes.len().min(4096)]);
    for line in s.trim_start_matches('\u{feff}').lines() {
        let l = line.trim();
        if l.is_empty() || l.starts_with('%') { continue; }
        if ["\\version", "\\header", "\\score", "\\new", "\\relative", "\\language", "\\include", "\\paper"].iter().any(|p| l.starts_with(p)) {
            return true;
        }
        if let Some((name, rest)) = l.split_once('=') {
            let name = name.trim();
            return !name.is_empty() && name.chars().all(|c| c.is_ascii_alphabetic()) && rest.trim_start().starts_with(['{', '\\', '<']);
        }
        return l.starts_with('{');
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    fn notes(song: &Song, bar: usize) -> Vec<(u8, u8)> {
        song.tracks[0].bars[bar].voices[0].beats.iter().flat_map(|b| b.notes.iter().map(|n| (n.string, n.fret))).collect()
    }

    fn bar_ticks(song: &Song, bar: usize) -> u32 {
        song.tracks[0].bars[bar].voices[0].beats.iter().filter(|b| !b.grace).map(|b| b.duration.ticks()).sum()
    }

    #[test]
    fn names_and_octaves() {
        assert_eq!(absolute_pitch("e,"), Some(40));
        assert_eq!(absolute_pitch("c'"), Some(60));
        assert_eq!(absolute_pitch("bes"), Some(58));
        assert_eq!(absolute_pitch("fis''"), Some(78));
        assert_eq!(absolute_pitch("ees"), Some(51));
        assert_eq!(absolute_pitch("as"), Some(56));
        assert_eq!(absolute_pitch("b,,"), Some(35));
        assert_eq!(key_signature("e", "dorian"), Some(2));
        assert_eq!(key_signature("a", "minor"), Some(0));
        assert_eq!(key_signature("bes", "major"), Some(-2));
        assert_eq!(key_signature("fis", "minor"), Some(3));
        assert_eq!(key_signature("e", "phrygian"), Some(0));
    }

    /// The METHOD.md layout: one variable shown as Staff and TabStaff becomes one track.
    #[test]
    fn staff_and_tab_share_one_track() {
        let src = r#"
\version "2.24.0"
% autor: agente
\header { title = "Isometric anchor" composer = "Stringed Hands" }
ejUno = {
  \time 4/4 \key e \minor \tempo 4 = 80
  e,8\6 g,\6 a,\5 b,\5 d\4 e\4 g\3 a\3 |
  <e,\6 b,\5 e\4>2 r2 |
}
\score {
  \new StaffGroup <<
    \new Staff { \clef "treble_8" \ejUno }
    \new TabStaff { \ejUno }
  >>
  \layout { }
}
"#;
        let s = parse(src.as_bytes()).unwrap();
        assert_eq!(s.meta.title, "Isometric anchor");
        assert_eq!(s.meta.artist, "Stringed Hands");
        assert_eq!(s.tracks.len(), 1);
        assert_eq!(s.master_bars.len(), 2);
        assert_eq!(s.tempos[0].bpm, 80.0);
        assert_eq!(s.master_bars[0].key, 1);
        // Low E string is index 0: frets 0 3 / 0 2 / 0 2 / 0 2.
        assert_eq!(notes(&s, 0), vec![(0, 0), (0, 3), (1, 0), (1, 2), (2, 0), (2, 2), (3, 0), (3, 2)]);
        assert_eq!(s.tracks[0].bars[1].voices[0].beats[0].notes.len(), 3);
        assert!(s.tracks[0].bars[1].voices[0].beats[1].notes.is_empty());
        assert_eq!(bar_ticks(&s, 0), 4 * TPQ);
    }

    /// 7/8 with sextuplets, ties, slides, hammer slurs and a bend.
    #[test]
    fn odd_meter_tuplets_and_effects() {
        let src = r#"
\header { title = "Prog etude 7/8" }
music = {
  \time 2,2,3 7/8 \tempo 8 = 210
  \mark \markup { "A" }
  a8\3( b\3) c'4\3~ c'8\3 d'\3\glissando e'\3 |
  \time 4/4
  \tuplet 6/4 { e'16\1 b\2 g\3 e'\1 b\2 g\3 } d'4\2\^ e'\2 r4 |
}
\score { \new TabStaff \music }
"#;
        let s = parse(src.as_bytes()).unwrap();
        assert_eq!(s.master_bars[0].time_sig, (7, 8));
        assert_eq!(s.master_bars[0].section.as_deref(), Some("A"));
        assert_eq!(s.master_bars[1].time_sig, (4, 4));
        assert_eq!(bar_ticks(&s, 0), 7 * TPQ / 2);
        assert_eq!(bar_ticks(&s, 1), 4 * TPQ);
        // Eighth = 210 → quarter = 105.
        assert_eq!(s.tempos[0].bpm, 105.0);
        let b0 = &s.tracks[0].bars[0].voices[0].beats;
        assert!(b0[0].notes[0].effects.hammer_origin);
        assert!(b0[1].notes[0].effects.hammer_destination);
        assert!(!b0[1].notes[0].effects.hammer_origin);
        assert!(b0[3].notes[0].tie_destination);
        assert_eq!(b0[4].notes[0].effects.slide, 1);
        let b1 = &s.tracks[0].bars[1].voices[0].beats;
        assert_eq!(b1[0].duration.tuplet, (6, 4));
        assert_eq!(b1[0].notes[0], Note { string: 5, fret: 0, ..Default::default() });
        // d' on the B string (fret 3) bent a tone to e'.
        let bend = b1[6].notes[0].effects.bend.unwrap();
        assert_eq!((bend.origin, bend.destination), (0.0, 2.0));
        assert!(b1[7].notes[0].tie_destination);
        assert_eq!((b1[7].notes[0].string, b1[7].notes[0].fret), (4, 3));
    }

    #[test]
    fn dead_notes_palm_mute_and_chords() {
        let src = r#"
riff = {
  \palmMuteOn e,16\6 e,\6 e,\6 e,\6 \palmMuteOff
  \xNotesOn <e,\6 a,\5 d\4>8 \xNotesOff
  \xNote g,8\6
  <e, b, e>4-> q4^\markup { "let ring" }
}
\score { \new TabStaff { \riff } }
"#;
        let s = parse(src.as_bytes()).unwrap();
        let b = &s.tracks[0].bars[0].voices[0].beats;
        assert!(b[0].notes[0].effects.palm_mute);
        assert!(!b[4].notes[0].effects.palm_mute);
        assert!(b[4].notes.iter().all(|n| n.effects.dead) && b[4].notes.len() == 3);
        assert!(b[5].notes[0].effects.dead && (b[5].notes[0].string, b[5].notes[0].fret) == (0, 3));
        // Chord without strings: one string each.
        let strings: Vec<u8> = b[6].notes.iter().map(|n| n.string).collect();
        assert_eq!(strings.len(), 3);
        assert!(b[6].notes.iter().all(|n| n.effects.accent));
        assert!(b[7].notes.iter().all(|n| n.effects.let_ring) && b[7].notes.len() == 3);
    }

    #[test]
    fn repeats_alternatives_and_seven_strings() {
        let src = r#"
\new TabStaff \with { stringTunings = \stringTuning <b,, e, a, d g b e'> } {
  \repeat volta 2 { b,,4\7 c,4 d,2 }
  \alternative { { e,1 } { f,1 } }
  \grace a,16 b,1\bar "|."
}
"#;
        let s = parse(src.as_bytes()).unwrap();
        assert_eq!(s.tracks[0].tuning.len(), 7);
        assert_eq!(s.master_bars.len(), 4);
        assert!(s.master_bars[0].repeat_start);
        assert_eq!(s.master_bars[1].alt_endings, vec![1]);
        assert_eq!(s.master_bars[1].repeat_end, Some(2));
        assert_eq!(s.master_bars[2].alt_endings, vec![2]);
        assert_eq!(notes(&s, 0)[0], (0, 0));
        let last = &s.tracks[0].bars[3].voices[0].beats;
        assert!(last[0].grace && !last[1].grace);
        assert_eq!(bar_ticks(&s, 3), 4 * TPQ);
    }

    #[test]
    fn relative_mode_and_errors() {
        let s = parse(br"\relative c' { c4 e g c | b, }").unwrap();
        let pitches: Vec<u8> = s.tracks[0].bars.iter().flat_map(|b| &b.voices[0].beats).flat_map(|b| &b.notes).map(|n| s.tracks[0].pitch(n).unwrap()).collect();
        assert_eq!(pitches, vec![60, 64, 67, 72, 59]);
        let e = parse(b"\\score { \\new TabStaff { c4 d3 } }").unwrap_err().to_string();
        assert!(e.contains("line 1") && e.contains("not a duration"), "{e}");
        let e = parse(b"music = { c4 d4\n").unwrap_err().to_string();
        assert!(e.contains("never closed"), "{e}");
    }

    #[test]
    fn header_title() {
        assert_eq!(title(b"\\version \"2.24\"\n\\header { title = \"Triad pair cascades\" }").as_deref(), Some("Triad pair cascades"));
        assert_eq!(title(b"{ c4 }"), None);
    }

    #[test]
    fn sniffing() {
        assert!(sniff(b"\xef\xbb\xbf% comment\n\\version \"2.24.0\"\n"));
        assert!(sniff(b"ejUno = { e,8 }"));
        assert!(!sniff(b"BCFZ...."));
        assert!(!sniff(b"<?xml version"));
    }
}
