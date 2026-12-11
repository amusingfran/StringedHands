//! Drawing primitives. Swift paints these with Core Graphics and knows nothing about music.
//! Coordinates are in points, document space (origin top-left, y down).

/// Colour role; DESIGN.md maps each to a token.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Role {
    /// `--ink-primary`: frets, stems, beams, curves.
    Ink,
    /// `--ink-muted`: bar numbers, tuning, ghost notes.
    Muted,
    /// `--notation-line`: strings, staff lines, ordinary bar lines.
    Staff,
    /// A track's colour in a multitrack score (0…7), mapped to the theme's hues.
    Accent(u8),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Anchor { Center, Left, Right }

#[derive(Debug, Clone, PartialEq)]
pub enum Prim {
    Line { x1: f32, y1: f32, x2: f32, y2: f32, width: f32, role: Role, dashed: bool },
    Rect { x: f32, y: f32, w: f32, h: f32, role: Role },
    Circle { x: f32, y: f32, r: f32, role: Role },
    /// An engraved notehead centred on (x, y), `w` wide: a filled oval tilted up to the right,
    /// or an X when `cross`.
    /// `open`: a hollow head (half and whole notes).
    Notehead { x: f32, y: f32, w: f32, cross: bool, open: bool, role: Role },
    /// Cubic Bézier, stroked.
    Curve { x1: f32, y1: f32, cx1: f32, cy1: f32, cx2: f32, cy2: f32, x2: f32, y2: f32, width: f32, role: Role },
    /// Text centred vertically on `y`. `knockout`: paint a canvas-coloured box under it (cuts the string line).
    Text { x: f32, y: f32, text: String, size: f32, bold: bool, anchor: Anchor, role: Role, knockout: bool },
    /// A SMuFL glyph (Bravura) with a Unicode Musical Symbols fallback.
    Glyph { x: f32, y: f32, smufl: u32, fallback: u32, size: f32, role: Role },
}

/// One line of music.
#[derive(Debug, Clone, PartialEq)]
pub struct System {
    pub x: f32,
    pub width: f32,
    /// Top of everything drawn (effects lane) and bottom (rhythm strip or last string).
    pub top: f32,
    pub bottom: f32,
    /// First and last string lines: the cursor spans these (and the rhythm strip).
    pub staff_top: f32,
    pub staff_bottom: f32,
    pub first_bar: usize,
    /// Exclusive.
    pub end_bar: usize,
    pub prims: Vec<Prim>,
}

/// Where a beat column sits, for the cursor and hit-testing.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Column {
    pub bar: usize,
    pub tick: u32,
    /// Ticks until the next column (or the bar end).
    pub ticks: u32,
    pub system: usize,
    /// Left edge and width of the column; notes are drawn at `x + note_dx`.
    pub x: f32,
    pub width: f32,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct BarSlot {
    pub system: usize,
    pub x: f32,
    pub width: f32,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Layout {
    pub systems: Vec<System>,
    /// Sorted by (bar, tick).
    pub columns: Vec<Column>,
    /// One per master bar.
    pub bars: Vec<BarSlot>,
    pub width: f32,
    pub height: f32,
    /// Horizontal offset of a note inside its column.
    pub note_dx: f32,
}
