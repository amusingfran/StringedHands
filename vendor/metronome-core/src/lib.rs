//! Sample-accurate, drift-free polyrhythm scheduling.
//!
//! Pure logic, no audio I/O: `Program` (what the user wrote) is compiled by
//! `Timeline::new` (allocates, validates) into exact sample-domain timing, and
//! `Sequencer` (allocation-free) yields `Event`s for the audio callback.

pub mod model;
pub mod ratio;
pub mod sequencer;
pub mod timeline;

pub use model::*;
pub use ratio::Ratio;
pub use sequencer::{Event, Sequencer, events_until};
pub use timeline::{ProgramError, Timeline};
