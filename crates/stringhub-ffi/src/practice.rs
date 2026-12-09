//! Session clock and journal for Swift. Times are monotonic seconds from the caller
//! (`ProcessInfo.systemUptime`), dates `AAAA-MM-DD` and times `HH:MM` in the user's time zone.

use std::sync::{Arc, Mutex};

use journal as jr;
use session as ss;

use crate::HubError;

fn io(e: std::io::Error) -> HubError { HubError::File { message: e.to_string() } }

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct BlockSpec {
    pub title: String,
    pub minutes: f64,
    pub resource: Option<String>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Enum)]
pub enum SessionEvent {
    BlockEnded { index: u32, title: String, minutes: f64 },
    SessionEnded { practiced_minutes: f64 },
    BreakDue,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct SessionView {
    pub guided: bool,
    pub running: bool,
    pub finished: bool,
    pub title: String,
    pub next_title: Option<String>,
    pub resource: Option<String>,
    pub index: u32,
    pub count: u32,
    /// Guided: seconds left in the block. Free: seconds elapsed.
    pub clock: f64,
    /// "14:25" (guided) or "00:38:12" (free).
    pub clock_text: String,
    pub progress: f64,
    pub practiced: f64,
    pub block_elapsed: f64,
}

#[derive(uniffi::Object)]
pub struct PracticeSession {
    s: Mutex<ss::Session>,
}

fn events(v: Vec<ss::Event>) -> Vec<SessionEvent> {
    v.into_iter()
        .map(|e| match e {
            ss::Event::BlockEnded { index, title, seconds } => SessionEvent::BlockEnded { index: index as u32, title, minutes: seconds / 60.0 },
            ss::Event::SessionEnded { practiced } => SessionEvent::SessionEnded { practiced_minutes: practiced / 60.0 },
            ss::Event::BreakDue => SessionEvent::BreakDue,
        })
        .collect()
}

#[uniffi::export]
impl PracticeSession {
    #[uniffi::constructor]
    pub fn guided(blocks: Vec<BlockSpec>, now: f64) -> Arc<PracticeSession> {
        let b = blocks.into_iter().map(|b| ss::Block { title: b.title, seconds: b.minutes * 60.0, resource: b.resource }).collect();
        Arc::new(PracticeSession { s: Mutex::new(ss::Session::guided(b, now)) })
    }

    #[uniffi::constructor]
    pub fn free(now: f64) -> Arc<PracticeSession> { Arc::new(PracticeSession { s: Mutex::new(ss::Session::free(now)) }) }

    pub fn pause(&self, now: f64) { self.s.lock().unwrap().pause(now) }
    pub fn resume(&self, now: f64) { self.s.lock().unwrap().resume(now) }
    pub fn pause_idle(&self, now: f64, idle: f64) { self.s.lock().unwrap().pause_idle(now, idle) }
    pub fn tick(&self, now: f64) -> Vec<SessionEvent> { events(self.s.lock().unwrap().tick(now)) }
    pub fn next(&self, now: f64) -> Vec<SessionEvent> { events(self.s.lock().unwrap().next(now)) }
    pub fn extend(&self, minutes: f64, now: f64) { self.s.lock().unwrap().extend(minutes * 60.0, now) }
    pub fn break_taken(&self, now: f64) { self.s.lock().unwrap().break_taken(now) }

    pub fn view(&self, now: f64) -> SessionView {
        let s = self.s.lock().unwrap();
        let v = s.view(now);
        let guided = v.mode == ss::Mode::Guided;
        SessionView {
            guided,
            running: v.running,
            finished: v.finished,
            clock_text: ss::format_clock(v.clock, !guided),
            title: v.title,
            next_title: v.next_title,
            resource: s.current().resource.clone(),
            index: v.index as u32,
            count: v.count as u32,
            clock: v.clock,
            progress: v.progress,
            practiced: v.practiced,
            block_elapsed: v.block_elapsed,
        }
    }
}

#[uniffi::export]
pub fn format_clock(seconds: f64, always_hours: bool) -> String { ss::format_clock(seconds, always_hours) }

#[uniffi::export]
pub fn long_date(date: String) -> String { jr::long_date(&date) }

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct JournalEntry {
    pub time: String,
    pub resource: String,
    pub minutes: u32,
    pub bpm: Option<u32>,
    pub rating: Option<u8>,
    pub note: Option<String>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ReminderItem {
    pub text: String,
    pub resource: Option<String>,
    pub date: Option<String>,
    pub done: bool,
    pub line: u32,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct PracticeTotals {
    pub today: u32,
    pub week: u32,
    pub streak: u32,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct DatedEntry {
    pub date: String,
    pub time: String,
    pub resource: String,
    pub minutes: u32,
    pub bpm: Option<u32>,
    pub rating: Option<u8>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct HistoryItem {
    pub date: String,
    pub minutes: u32,
    pub max_bpm: Option<u32>,
}

/// The journal in the user's data folder.
#[derive(uniffi::Object)]
pub struct JournalStore {
    j: jr::Journal,
}

#[uniffi::export]
impl JournalStore {
    #[uniffi::constructor]
    pub fn new(root: String) -> Arc<JournalStore> { Arc::new(JournalStore { j: jr::Journal::new(root) }) }

    pub fn day_path(&self, date: String) -> String { self.j.day_path(&date).to_string_lossy().into() }
    pub fn day(&self, date: String) -> Result<String, HubError> { self.j.day(&date).map_err(io) }
    pub fn save_day(&self, date: String, body: String) -> Result<(), HubError> { self.j.save_day(&date, &body).map_err(io) }

    pub fn append(&self, date: String, entry: JournalEntry) -> Result<String, HubError> {
        let e = jr::Entry { time: entry.time, resource: entry.resource, minutes: entry.minutes, bpm: entry.bpm, rating: entry.rating, note: entry.note };
        self.j.append(&date, &e).map_err(io)?;
        Ok(e.line())
    }

    pub fn reminders(&self) -> Result<Vec<ReminderItem>, HubError> {
        Ok(self
            .j
            .reminders()
            .map_err(io)?
            .into_iter()
            .map(|r| ReminderItem { text: r.text, resource: r.resource, date: r.date, done: r.done, line: r.line as u32 })
            .collect())
    }

    pub fn add_reminder(&self, text: String, resource: Option<String>, date: Option<String>) -> Result<bool, HubError> {
        self.j.add_reminder(&text, resource.as_deref(), date.as_deref()).map_err(io)
    }

    pub fn set_done(&self, line: u32, done: bool) -> Result<(), HubError> { self.j.set_done(line as usize, done).map_err(io) }

    pub fn notes(&self, resource: String) -> Result<String, HubError> { self.j.notes(&resource).map_err(io) }

    pub fn save_notes(&self, resource: String, body: String, date: String) -> Result<(), HubError> {
        self.j.save_notes(&resource, &body, &date).map_err(io)
    }

    pub fn totals(&self, today: String) -> Result<PracticeTotals, HubError> {
        let t = self.j.totals(&today).map_err(io)?;
        Ok(PracticeTotals { today: t.today, week: t.week, streak: t.streak })
    }

    /// Every practice entry, oldest first: the raw material for Statistics.
    pub fn entries(&self) -> Result<Vec<DatedEntry>, HubError> {
        Ok(self
            .j
            .entries()
            .map_err(io)?
            .into_iter()
            .map(|(date, e)| DatedEntry { date, time: e.time, resource: e.resource, minutes: e.minutes, bpm: e.bpm, rating: e.rating })
            .collect())
    }

    pub fn history(&self, resource: String, limit: u32) -> Result<Vec<HistoryItem>, HubError> {
        Ok(self
            .j
            .history(&resource, limit as usize)
            .map_err(io)?
            .into_iter()
            .map(|h| HistoryItem { date: h.date, minutes: h.minutes, max_bpm: h.max_bpm })
            .collect())
    }
}
