use crate::{ConfigError, Keymap};

/// Reads a whole config. Bad lines are reported and skipped.
pub fn parse(source: &str) -> (Keymap, Vec<ConfigError>) {
    todo!("parse {} bytes", source.len())
}
