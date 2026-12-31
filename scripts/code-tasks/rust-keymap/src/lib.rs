//! Key bindings read from a config file. See README.md.

mod key;
mod parse;

pub use key::{Key, KeyCode, Modifiers};
pub use parse::parse;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Action {
    pub name: String,
    pub argument: Option<String>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct ConfigError {
    /// Counted from 1.
    pub line: usize,
    pub kind: ErrorKind,
}

#[derive(Debug, PartialEq, Eq)]
pub enum ErrorKind {
    UnknownStatement(String),
    BadKey(String),
    MissingKey,
    MissingAction,
    BadAction(String),
    /// A quote that never closes, or an escape other than \" and \\.
    BadString,
    /// Anything after a complete statement.
    Trailing(String),
    /// One of the two sequences is the start of the other.
    Clash { line: usize },
    NotBound,
}

#[derive(Debug, Default)]
pub struct Keymap {
    pub(crate) bindings: Vec<Binding>,
}

#[derive(Debug)]
pub(crate) struct Binding {
    pub keys: Vec<Key>,
    pub action: Action,
    pub line: usize,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Lookup<'a> {
    Action(&'a Action),
    /// The keys start a longer sequence.
    Pending,
    None,
}

impl Keymap {
    pub fn lookup(&self, keys: &[Key]) -> Lookup<'_> {
        todo!("look up {} keys in {} bindings", keys.len(), self.bindings.len())
    }
}
