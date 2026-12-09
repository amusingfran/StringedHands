//! Practice session clock. Pure logic: the caller passes a monotonic time in seconds, so the
//! same code runs in tests, in the app (driven by a 1 Hz timer only while a session runs) and in
//! the agent.
//!
//! *Guided*: a list of blocks, each with a duration; the clock counts down the current block and
//! reports `BlockEnded`. *Free*: one open block that counts up. Both count active practice
//! (running time) and report `BreakDue` every `BREAK_EVERY` seconds of it.

/// A rest for the hands is suggested after this much active practice (DESIGN: 50 min).
pub const BREAK_EVERY: f64 = 50.0 * 60.0;

#[derive(Debug, Clone, PartialEq)]
pub struct Block {
    pub title: String,
    pub seconds: f64,
    /// Path or name of the resource the block opens (tab, method, video), if any.
    pub resource: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Guided,
    Free,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Event {
    /// The current guided block reached its end (the clock keeps it, paused, until `next`/`repeat`).
    BlockEnded { index: usize, title: String, seconds: f64 },
    /// The last guided block was closed with `next`.
    SessionEnded { practiced: f64 },
    /// Enough active practice for a break.
    BreakDue,
}

#[derive(Debug, Clone, PartialEq)]
pub struct View {
    pub mode: Mode,
    pub running: bool,
    pub finished: bool,
    /// Guided: block title. Free: "Free practice".
    pub title: String,
    pub next_title: Option<String>,
    pub index: usize,
    pub count: usize,
    /// Guided: seconds left in the block (never negative). Free: seconds elapsed.
    pub clock: f64,
    /// Guided: 0..1 through the block. Free: 0.
    pub progress: f64,
    /// Running time of the whole session.
    pub practiced: f64,
    /// The current block's own running time.
    pub block_elapsed: f64,
}

#[derive(Debug, Clone)]
pub struct Session {
    mode: Mode,
    blocks: Vec<Block>,
    index: usize,
    /// Running time already banked in the current block / session / since the last break.
    block_elapsed: f64,
    practiced: f64,
    since_break: f64,
    /// Running since this time (None = paused).
    since: Option<f64>,
    ended_reported: bool,
    finished: bool,
}

impl Session {
    /// A guided session; empty `blocks` falls back to free practice.
    pub fn guided(blocks: Vec<Block>, now: f64) -> Session {
        let blocks: Vec<Block> = blocks.into_iter().filter(|b| b.seconds > 0.0).collect();
        if blocks.is_empty() {
            return Session::free(now);
        }
        Session::new(Mode::Guided, blocks, now)
    }

    pub fn free(now: f64) -> Session {
        Session::new(Mode::Free, vec![Block { title: "Free practice".into(), seconds: f64::INFINITY, resource: None }], now)
    }

    fn new(mode: Mode, blocks: Vec<Block>, now: f64) -> Session {
        Session {
            mode,
            blocks,
            index: 0,
            block_elapsed: 0.0,
            practiced: 0.0,
            since_break: 0.0,
            since: Some(now),
            ended_reported: false,
            finished: false,
        }
    }

    pub fn mode(&self) -> Mode { self.mode }
    pub fn blocks(&self) -> &[Block] { &self.blocks }
    pub fn current(&self) -> &Block { &self.blocks[self.index] }
    pub fn is_running(&self) -> bool { self.since.is_some() }

    /// Bank running time up to `now`.
    fn settle(&mut self, now: f64) {
        if let Some(t) = self.since {
            let d = (now - t).max(0.0);
            self.block_elapsed += d;
            self.practiced += d;
            self.since_break += d;
            self.since = Some(now);
        }
    }

    pub fn pause(&mut self, now: f64) {
        self.settle(now);
        self.since = None;
    }

    /// Pause because nobody practised for `idle` seconds: the idle stretch is taken back out of the
    /// block, the session and the break counter (never below what the current block already banked).
    pub fn pause_idle(&mut self, now: f64, idle: f64) {
        self.pause(now);
        let d = idle.max(0.0).min(self.block_elapsed);
        self.block_elapsed -= d;
        self.practiced = (self.practiced - d).max(0.0);
        self.since_break = (self.since_break - d).max(0.0);
    }

    pub fn resume(&mut self, now: f64) {
        if !self.finished && self.since.is_none() {
            self.since = Some(now);
        }
    }

    /// Advance; returns what happened since the last call.
    pub fn tick(&mut self, now: f64) -> Vec<Event> {
        self.settle(now);
        let mut ev = Vec::new();
        if self.since_break >= BREAK_EVERY {
            self.since_break -= BREAK_EVERY;
            ev.push(Event::BreakDue);
        }
        if self.mode == Mode::Guided && !self.ended_reported && self.block_elapsed >= self.current().seconds {
            let b = self.current().clone();
            // The block's time is exactly its duration; the clock stops until the user decides.
            let over = self.block_elapsed - b.seconds;
            self.block_elapsed = b.seconds;
            self.practiced -= over;
            self.since_break -= over;
            self.since = None;
            self.ended_reported = true;
            ev.push(Event::BlockEnded { index: self.index, title: b.title, seconds: b.seconds });
        }
        ev
    }

    /// Close the current block and start the next (guided). In free mode this starts a new
    /// free block (e.g. when the user switches resource). Returns `SessionEnded` after the last.
    pub fn next(&mut self, now: f64) -> Vec<Event> {
        self.settle(now);
        if self.mode == Mode::Free {
            self.block_elapsed = 0.0;
            self.since = Some(now);
            return vec![];
        }
        if self.index + 1 >= self.blocks.len() {
            self.since = None;
            self.finished = true;
            return vec![Event::SessionEnded { practiced: self.practiced }];
        }
        self.index += 1;
        self.block_elapsed = 0.0;
        self.ended_reported = false;
        self.since = Some(now);
        vec![]
    }

    /// Give the current block `seconds` more (DESIGN: "Repetir 5 min") and keep going.
    pub fn extend(&mut self, seconds: f64, now: f64) {
        self.settle(now);
        if self.mode == Mode::Guided {
            let b = &mut self.blocks[self.index];
            b.seconds = self.block_elapsed + seconds;
            self.ended_reported = false;
            self.finished = false;
            self.since = Some(now);
        }
    }

    /// Reset the break counter (the user took the rest).
    pub fn break_taken(&mut self, now: f64) {
        self.settle(now);
        self.since_break = 0.0;
    }

    pub fn view(&self, now: f64) -> View {
        let running_extra = self.since.map_or(0.0, |t| (now - t).max(0.0));
        let elapsed = self.block_elapsed + running_extra;
        let b = self.current();
        let (clock, progress) = match self.mode {
            Mode::Guided => ((b.seconds - elapsed).max(0.0), (elapsed / b.seconds).clamp(0.0, 1.0)),
            Mode::Free => (elapsed, 0.0),
        };
        View {
            mode: self.mode,
            running: self.since.is_some(),
            finished: self.finished,
            title: b.title.clone(),
            next_title: match self.mode {
                Mode::Guided => self.blocks.get(self.index + 1).map(|b| b.title.clone()),
                Mode::Free => None,
            },
            index: self.index,
            count: self.blocks.len(),
            clock,
            progress,
            practiced: self.practiced + running_extra,
            block_elapsed: elapsed,
        }
    }
}

/// `mm:ss` below an hour, `h:mm:ss` from there (DESIGN: `14:25`, `00:38:12` in free mode).
pub fn format_clock(seconds: f64, always_hours: bool) -> String {
    let s = seconds.max(0.0).floor() as u64;
    let (h, m, sec) = (s / 3600, (s / 60) % 60, s % 60);
    if h > 0 || always_hours { format!("{h:02}:{m:02}:{sec:02}") } else { format!("{m:02}:{sec:02}") }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn b(t: &str, min: f64) -> Block { Block { title: t.into(), seconds: min * 60.0, resource: None } }

    #[test]
    fn guided_counts_down_and_stops_at_the_end_of_a_block() {
        let mut s = Session::guided(vec![b("Calentamiento", 10.0), b("Repertorio", 20.0)], 0.0);
        assert!(s.tick(300.0).is_empty());
        let v = s.view(300.0);
        assert_eq!((v.title.as_str(), v.clock, v.next_title.as_deref()), ("Calentamiento", 300.0, Some("Repertorio")));
        assert!((v.progress - 0.5).abs() < 1e-9);
        let ev = s.tick(612.0);
        assert_eq!(ev, vec![Event::BlockEnded { index: 0, title: "Calentamiento".into(), seconds: 600.0 }]);
        // Time past the end is not counted and the clock waits.
        assert!(!s.is_running());
        assert_eq!(s.view(700.0).practiced, 600.0);
        assert!(s.tick(800.0).is_empty(), "reported once");
        s.next(820.0);
        let v = s.view(880.0);
        assert_eq!((v.title.as_str(), v.clock, v.index), ("Repertorio", 1140.0, 1));
        assert_eq!(v.practiced, 660.0);
    }

    #[test]
    fn pause_does_not_count() {
        let mut s = Session::free(0.0);
        s.pause(100.0);
        s.resume(400.0);
        assert_eq!(s.view(450.0).clock, 150.0);
        assert_eq!(s.view(450.0).practiced, 150.0);
    }

    #[test]
    fn extend_repeats_part_of_a_block() {
        let mut s = Session::guided(vec![b("Escalas", 1.0)], 0.0);
        assert_eq!(s.tick(70.0).len(), 1);
        s.extend(300.0, 75.0);
        assert!(s.is_running());
        assert_eq!(s.view(75.0).clock, 300.0);
        assert!(s.tick(374.0).is_empty());
        assert_eq!(s.tick(376.0).len(), 1);
        assert_eq!(s.next(380.0), vec![Event::SessionEnded { practiced: 360.0 }]);
        assert!(s.view(380.0).finished);
    }

    #[test]
    fn break_is_due_every_fifty_minutes_of_running_time() {
        let mut s = Session::free(0.0);
        assert!(s.tick(49.0 * 60.0).is_empty());
        s.pause(49.0 * 60.0);
        s.resume(70.0 * 60.0); // paused time does not count
        assert!(s.tick(70.0 * 60.0 + 59.0).is_empty());
        assert_eq!(s.tick(71.0 * 60.0), vec![Event::BreakDue]);
        assert!(s.tick(100.0 * 60.0).is_empty());
        s.break_taken(100.0 * 60.0);
        assert!(s.tick(149.0 * 60.0).is_empty());
        assert_eq!(s.tick(150.0 * 60.0), vec![Event::BreakDue]);
    }

    #[test]
    fn empty_guided_is_free() {
        assert_eq!(Session::guided(vec![], 0.0).mode(), Mode::Free);
    }

    #[test]
    fn clock_format() {
        assert_eq!(format_clock(865.4, false), "14:25");
        assert_eq!(format_clock(2292.0, true), "00:38:12");
        assert_eq!(format_clock(3725.0, false), "01:02:05");
    }

    #[test]
    fn idle_pause_takes_the_idle_time_back() {
        let mut s = Session::free(0.0);
        s.tick(600.0);
        // Nothing happened since t = 300: pausing at 600 with 300 s idle leaves 5 minutes.
        s.pause_idle(600.0, 300.0);
        let v = s.view(700.0);
        assert!(!v.running);
        assert_eq!(v.practiced, 300.0);
        assert_eq!(v.block_elapsed, 300.0);
        // Never more than the block holds.
        s.resume(700.0);
        s.next(760.0);
        s.pause_idle(800.0, 1000.0);
        assert_eq!(s.view(800.0).block_elapsed, 0.0);
    }
}
