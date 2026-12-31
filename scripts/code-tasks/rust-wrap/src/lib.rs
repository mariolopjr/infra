//! Soft wrapping for a terminal text view.

use std::ops::Range;

/// Columns a character takes: 0 for combining marks, 2 for wide CJK and emoji, otherwise 1.
pub fn width(c: char) -> usize {
    match c as u32 {
        0x0300..=0x036F | 0x200D | 0xFE0F => 0,
        0x1100..=0x115F | 0x2E80..=0xA4CF | 0xAC00..=0xD7A3 | 0xF900..=0xFAFF => 2,
        0xFE30..=0xFE6F | 0xFF00..=0xFF60 | 0x1F300..=0x1FAFF => 2,
        _ => 1,
    }
}

/// Splits `text` into rows at most `columns` wide and returns the byte range of each row.
///
/// - Every "\n" ends a row and belongs to no row. Text ending in "\n" has an empty last row; empty text has one empty row.
/// - Rows break after a run of spaces. Spaces that don't fit stay at the end of the row they follow, past
///   the edge, so no row starts with a space, except the first row of a line that itself starts with spaces.
/// - A word wider than a whole row starts on a row of its own (unless it is already at the start of one, or
///   only spaces come before it on the line) and is broken wherever the row is full. What follows it carries
///   on in its last row.
/// - Never breaks between a character and the zero-width characters after it.
/// - A character wider than `columns` still gets a row, so wrapping always ends. `columns` 0 counts as 1.
///
/// Apart from the "\n"s, the rows cover the text exactly, in order.
pub fn wrap(text: &str, columns: usize) -> Vec<Range<usize>> {
    todo!("wrap {} bytes to {columns}", text.len())
}
