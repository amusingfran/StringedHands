//! Common horizontal spacing and staves → `Layout` (systems of primitives + cursor geometry).

pub mod cursor;
pub mod display;
mod engrave;
pub mod layout;

pub use cursor::{cursor_at, Cursor};
pub use display::*;
pub use layout::{layout, layout_tracks, Mode, Options, View};
