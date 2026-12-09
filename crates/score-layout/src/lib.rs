//! Common horizontal spacing and staves → `Layout` (systems of primitives + cursor geometry).

pub mod cursor;
pub mod display;
pub mod layout;

pub use cursor::{cursor_at, Cursor};
pub use display::*;
pub use layout::{layout, Mode, Options, View};
