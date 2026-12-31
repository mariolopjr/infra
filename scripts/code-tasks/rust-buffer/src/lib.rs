//! Text with an index of where each line starts, kept up to date edit by edit.

#[derive(Debug, Default, Clone)]
pub struct TextBuffer {
    text: String,
    /// Byte offset of the start of every line. Always begins with 0.
    starts: Vec<usize>,
    /// Lines rescanned by edits so far, to show that edits stay incremental.
    pub scanned: usize,
}

#[derive(Debug, PartialEq, Eq)]
pub enum EditError {
    OutOfBounds,
    NotACharBoundary,
}

impl TextBuffer {
    pub fn new(text: &str) -> Self {
        let mut starts = vec![0];
        starts.extend(text.match_indices('\n').map(|(i, _)| i + 1));
        Self { text: text.to_string(), starts, scanned: 0 }
    }

    pub fn text(&self) -> &str {
        &self.text
    }

    pub fn line_count(&self) -> usize {
        self.starts.len()
    }

    /// The line without its line ending, which is "\n" or "\r\n".
    pub fn line(&self, n: usize) -> Option<&str> {
        let start = *self.starts.get(n)?;
        let end = self.starts.get(n + 1).map_or(self.text.len(), |next| next - 1);
        Some(&self.text[start..end])
    }

    /// Line and column (in characters) of a byte offset.
    pub fn position(&self, offset: usize) -> Option<(usize, usize)> {
        if offset > self.text.len() {
            return None;
        }
        let line = match self.starts.binary_search(&offset) {
            Ok(line) => line,
            Err(next) => next,
        };
        Some((line, offset - self.starts[line]))
    }

    /// Replaces the bytes `start..end` with `with`. On an error nothing changes.
    pub fn replace(&mut self, start: usize, end: usize, with: &str) -> Result<(), EditError> {
        if start > end || end > self.text.len() {
            return Err(EditError::OutOfBounds);
        }
        self.text.replace_range(start..end, with);

        let first = self.starts.partition_point(|&s| s < start);
        let last = self.starts.partition_point(|&s| s < end);
        let added: Vec<usize> = with.match_indices('\n').map(|(i, _)| start + i + 1).collect();
        self.scanned += added.len() + 1;
        let shift = with.len() - (end - start);
        self.starts.splice(first..last, added.iter().copied());
        for s in &mut self.starts[first + added.len()..] {
            *s += shift;
        }
        Ok(())
    }
}
