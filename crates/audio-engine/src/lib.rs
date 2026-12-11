//! Stringed Hands's audio output: one stream, sources mixed in a real-time `Transport`.

pub mod engine;
pub mod instrument;
pub mod metro;
pub mod offline;
pub mod output;
pub mod schedule;
pub mod synth;
pub mod transport;

pub use engine::{Engine, EngineError, Stale};
pub use offline::{render_offline, render_offline_with};
pub use instrument::Instrument;
pub use metro::{metronome, MetroError, MetroLink, Renderer};
pub use schedule::{ClickEvent, NoteEvent, OffEvent, Score};
pub use transport::{Command, Shared, Transport};
