//! What `tasks` and `gauntlet` both know: a task's file, and what a planned task says in its body. Reads text, writes none.

use std::collections::HashMap;
use std::fmt::Write as _;
use std::path::{Component, Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

pub const STATUSES: &[&str] = &["in-progress", "todo", "draft", "completed", "scrapped"];
pub const TYPES: &[&str] = &["milestone", "epic", "feature", "bug", "task"];
pub const PRIORITIES: &[&str] = &["critical", "high", "normal", "low", "deferred"];

pub fn split(text: &str) -> Vec<String> {
    text.split([',', ' ', '\n', '\t']).filter(|w| !w.is_empty()).map(Into::into).collect()
}

pub fn one_of(what: &str, value: &str, list: &[&str]) -> Result<String, String> {
    let value = value.to_lowercase().replace('_', "-");
    let value = match (what, value.as_str()) {
        ("status", "done" | "closed") => "completed",
        ("status", "started" | "doing") => "in-progress",
        ("status", "open") => "todo",
        ("status", "dropped" | "cancelled") => "scrapped",
        (_, value) => value,
    };
    if list.contains(&value) { Ok(value.into()) } else { Err(format!("no {what} `{value}`. There is: {}", list.join(" "))) }
}

// --- Front matter: as much YAML as task files hold

pub type Field<'a> = (&'a str, &'a str, Vec<&'a str>);

/// Each `key: value` with the lines that belong to it, and the text after the front matter
pub fn front(text: &str) -> Result<(Vec<Field<'_>>, &str), String> {
    let (mut at, mut open, mut fields) = (0, false, Vec::<Field>::new());
    for line in text.split_inclusive('\n') {
        at += line.len();
        let line = line.trim_end_matches(['\n', '\r']);
        if !open {
            if line.trim().is_empty() {
                continue;
            }
            if line.trim_end() != "---" {
                break;
            }
            open = true;
        } else if line.trim_end() == "---" {
            return Ok((fields, &text[at..]));
        } else if line.is_empty() || line.starts_with([' ', '\t', '-']) {
            if let Some(field) = fields.last_mut() {
                field.2.push(line);
            }
        } else if !line.starts_with('#') {
            let pair = line.split_once(':').filter(|(k, v)| !k.contains(['"', '\'', '<']) && (v.is_empty() || v.starts_with([' ', '\t'])));
            let (key, value) = pair.ok_or(format!("cannot read `{line}`"))?;
            // What a merge that keeps both sides leaves
            if fields.iter().any(|f| f.0 == key.trim_end()) {
                return Err(format!("{key} is there twice"));
            }
            fields.push((key.trim_end(), value.trim(), vec![]));
        }
    }
    Err(if open { "the front matter does not end" } else { "no front matter" }.into())
}

/// The text in the quotes, and what comes after them
pub fn unquote(text: &str) -> Option<(String, &str)> {
    let mut chars = text.chars();
    let quote = chars.next()?;
    let mut out = String::new();
    loop {
        let c = chars.next()?;
        if c == quote {
            if quote == '"' || !chars.as_str().starts_with('\'') {
                return Some((out, chars.as_str()));
            }
            chars.next();
            out.push(c);
        } else if c != '\\' || quote == '\'' {
            out.push(c);
        } else {
            let c = chars.next()?;
            let mut code = |n| u32::from_str_radix(&chars.by_ref().take(n).collect::<String>(), 16).ok().and_then(char::from_u32);
            out.push(match c {
                'n' => '\n',
                't' => '\t',
                'r' => '\r',
                '0' => '\0',
                'a' => '\x07',
                'b' => '\x08',
                'v' => '\x0b',
                'f' => '\x0c',
                'e' => '\x1b',
                'N' => '\u{85}',
                'L' => '\u{2028}',
                'P' => '\u{2029}',
                'x' => code(2)?,
                'u' => code(4)?,
                'U' => code(8)?,
                other => other,
            });
        }
    }
}

pub fn scalar(value: &str, more: &[&str]) -> Result<String, String> {
    if let Some(block) = value.chars().next().filter(|c| "|>".contains(*c)) {
        let pad = more.iter().filter(|l| !l.trim().is_empty()).map(|l| l.len() - l.trim_start().len()).min().unwrap_or(0);
        let lines: Vec<_> = more.iter().map(|l| l.get(pad..).unwrap_or("")).collect();
        return Ok(lines.join(if block == '|' { "\n" } else { " " }).trim_end().into());
    }
    let whole = std::iter::once(value).chain(more.iter().map(|l| l.trim())).filter(|l| !l.is_empty()).collect::<Vec<_>>().join(" ");
    if whole.starts_with(['"', '\'']) {
        let (text, rest) = unquote(&whole).ok_or(format!("the quotes in {whole} do not end"))?;
        return if rest.trim().is_empty() || rest.starts_with(" #") { Ok(text) } else { Err(format!("there is text after the quotes in {whole}")) };
    }
    let text = if whole.starts_with('#') { "" } else { whole.split_once(" #").map_or(&*whole, |w| w.0).trim_end() };
    Ok(if matches!(text, "~" | "null") { "" } else { text }.into())
}

pub fn list(value: &str, more: &[&str]) -> Result<Vec<String>, String> {
    let items: Vec<String> = if value.starts_with('[') {
        let whole = format!("{value}{}", more.concat());
        let inner = whole.strip_prefix('[').and_then(|w| w.split_once(']')).ok_or(format!("the list {value} does not end"))?.0;
        commas(inner).into_iter().map(Into::into).collect()
    } else if value.is_empty() || value.starts_with('#') {
        let rows = more.iter().map(|l| l.trim()).filter(|l| !l.is_empty() && !l.starts_with('#'));
        rows.map(|l| l.strip_prefix('-').map(Into::into).ok_or(format!("want a list, have `{l}`"))).collect::<Result<_, _>>()?
    } else {
        vec![value.into()]
    };
    let items: Vec<_> = items.iter().map(|i| scalar(i.trim(), &[])).collect::<Result<_, _>>()?;
    Ok(items.into_iter().filter(|i| !i.is_empty()).collect())
}

/// The parts between commas, but not those in quotes or braces
fn commas(text: &str) -> Vec<&str> {
    let (mut quote, mut deep, mut from, mut out) = (None, 0, 0, vec![]);
    for (i, c) in text.char_indices() {
        match (quote, c) {
            (Some(q), _) if q == c => quote = None,
            (Some(_), _) => {}
            (None, '"' | '\'') if text[from..i].trim().is_empty() => quote = Some(c),
            (None, '{') => deep += 1,
            (None, '}') => deep -= 1,
            (None, ',') if deep == 0 => {
                out.push(&text[from..i]);
                from = i + 1;
            }
            _ => {}
        }
    }
    out.push(&text[from..]);
    out
}

/// A text as YAML: bare where nobody can take it for something else
pub fn yaml(text: &str) -> String {
    if text.chars().any(|c| c.is_control() || "\u{2028}\u{2029}\u{feff}".contains(c)) {
        return js(text);
    }
    let odd = text.is_empty()
        || text.trim() != text
        || text.starts_with(['-', '?', ':', ',', '[', ']', '{', '}', '#', '&', '*', '!', '|', '>', '\'', '"', '%', '@', '`', '~', '=', '<'])
        || text.ends_with(':')
        || text.contains(": ")
        || text.contains(" #")
        || text.starts_with(|c: char| c.is_ascii_digit() || "+.".contains(c))
        || ["true", "false", "yes", "no", "on", "off", "null", "y", "n"].contains(&text.to_lowercase().as_str());
    if odd { format!("'{}'", text.replace('\'', "''")) } else { text.into() }
}

pub fn js(text: &str) -> String {
    let mut out = String::from("\"");
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\t' => out.push_str("\\t"),
            c if c.is_control() || "\u{2028}\u{2029}\u{feff}".contains(c) => _ = write!(out, "\\u{:04x}", c as u32),
            c => out.push(c),
        }
    }
    out + "\""
}

// --- Tasks

#[derive(Clone, Default)]
pub struct Task {
    pub id: String,
    /// In the task folder
    pub path: String,
    pub title: String,
    pub status: String,
    pub kind: String,
    pub priority: String,
    pub tags: Vec<String>,
    pub created: String,
    pub parent: String,
    /// The only end that has the edge
    pub blocked_by: Vec<String>,
    /// Fields it does not know, kept as they are
    pub extra: String,
    pub body: String,
}

impl Task {
    pub fn parse(path: &str, text: &str) -> Result<Task, String> {
        let text = text.replace("\r\n", "\n");
        let (fields, body) = front(&text)?;
        let mut b = Task { id: id_of(path), path: path.into(), body: trim(body).into(), ..Default::default() };
        for (key, value, more) in fields {
            let to = match key {
                "title" => &mut b.title,
                "status" => &mut b.status,
                "type" => &mut b.kind,
                "priority" => &mut b.priority,
                "created_at" => &mut b.created,
                "parent" => &mut b.parent,
                "tags" | "blocked_by" => {
                    *(if key == "tags" { &mut b.tags } else { &mut b.blocked_by }) = list(value, &more)?;
                    continue;
                }
                _ => {
                    _ = writeln!(b.extra, "{}", format!("{key}: {value}").trim_end());
                    more.iter().for_each(|l| _ = writeln!(b.extra, "{l}"));
                    continue;
                }
            };
            *to = scalar(value, &more)?;
        }
        for (field, default) in [(&mut b.kind, "task"), (&mut b.priority, "normal")] {
            if field.is_empty() {
                *field = default.into();
            }
        }
        Ok(b)
    }

    pub fn render(&self) -> String {
        let mut out = format!("---\ntitle: {}\nstatus: {}\ntype: {}\n", yaml(&self.title), yaml(&self.status), yaml(&self.kind));
        let list = |key: &str, items: &[String]| match items {
            [] => String::new(),
            items => format!("{key}:\n{}", items.iter().map(|i| format!("    - {}\n", yaml(i))).collect::<String>()),
        };
        let (tags, blocked_by) = (list("tags", &self.tags), list("blocked_by", &self.blocked_by));
        if self.priority != "normal" {
            _ = writeln!(out, "priority: {}", yaml(&self.priority));
        }
        out += &tags;
        if !self.created.is_empty() {
            _ = writeln!(out, "created_at: {}", self.created);
        }
        if !self.parent.is_empty() {
            _ = writeln!(out, "parent: {}", yaml(&self.parent));
        }
        out += &blocked_by;
        out += &self.extra;
        out += "---\n";
        if !self.body.is_empty() {
            _ = write!(out, "\n{}\n", self.body);
        }
        out
    }

    pub fn closed(&self) -> bool {
        self.status == "completed" || self.status == "scrapped"
    }
    /// A milestone or an epic is done through what is under it
    pub fn holds(&self) -> bool {
        self.kind == "milestone" || self.kind == "epic"
    }
}

pub fn id_of(path: &str) -> String {
    path.rsplit('/').next().unwrap().trim_end_matches(".md").split("--").next().unwrap().into()
}

pub fn trim(body: &str) -> &str {
    body.trim_start_matches(['\n', '\r']).trim_end()
}

pub fn slug(title: &str) -> String {
    let mut out = String::new();
    for c in title.to_lowercase().chars().map(|c| if c == ' ' || c == '_' { '-' } else { c }) {
        if out.len() + c.len_utf8() > 50 {
            break;
        }
        if c.is_alphanumeric() || c == '-' && !out.is_empty() && !out.ends_with('-') {
            out.push(c);
        }
    }
    out.trim_end_matches('-').into()
}

/// Now, or `later` ms after it, in UTC: tasks made in one go keep their order
pub fn clock(later: i64) -> String {
    let ms = (SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_millis() as i64 + later) as u64;
    let (days, day) = ((ms / 86_400_000) as i64, ms % 86_400_000);
    // Howard Hinnant's civil_from_days, for dates after 1970
    let z = days + 719_468;
    let (era, doe) = (z / 146_097, z % 146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let (d, m) = (doy - (153 * mp + 2) / 5 + 1, if mp < 10 { mp + 3 } else { mp - 9 });
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y}-{m:02}-{d:02}T{:02}:{:02}:{:02}.{:03}Z", day / 3_600_000, day / 60_000 % 60, day / 1000 % 60, day % 1000)
}

// --- What a planned task says in its body

pub struct Line<'a> {
    pub text: &'a str,
    /// In a ``` block, where # and - mean nothing
    pub code: bool,
    /// Of a heading, else 0
    pub level: usize,
}

/// The ``` or ~~~ a line starts with, if it opens or closes a block, and what follows it
fn fence(line: &str) -> Option<(&str, &str)> {
    let bare = line.trim_start();
    let (mark, rest) = bare.split_at(bare.len() - bare.trim_start_matches(if bare.starts_with('~') { '~' } else { '`' }).len());
    // ```x``` on one line is no block
    (mark.len() >= 3 && line.len() - bare.len() < 4 && !(mark.starts_with('`') && rest.contains('`'))).then_some((mark, rest))
}

pub fn md(text: &str) -> Vec<Line<'_>> {
    let lines: Vec<&str> = text.split('\n').collect();
    let closes = |line: &str, open: &str| fence(line).is_some_and(|(mark, rest)| mark.starts_with(open) && rest.trim().is_empty());
    let mut open = "";
    lines.iter().enumerate().map(|(n, &text)| {
        if !open.is_empty() {
            if closes(text, open) {
                open = "";
            }
            return Line { text, code: true, level: 0 };
        }
        let bare = text.trim_start();
        // A list item can start with a block
        let item = bare.trim_start_matches(|c: char| c.is_ascii_digit()).strip_prefix(['-', '*', '+', '.']).filter(|t| t.starts_with(' ')).unwrap_or(bare);
        if let Some((mark, _)) = fence(item) && lines[n + 1..].iter().any(|l| closes(l, mark)) {
            // One that never ends is text, or it would hide every box after it
            open = mark;
            return Line { text, code: true, level: 0 };
        }
        let level = bare.len() - bare.trim_start_matches('#').len();
        let heading = level <= 6 && text.len() == bare.len() && matches!(bare.as_bytes().get(level), None | Some(b' '));
        Line { text, code: false, level: if heading { level } else { 0 } }
    }).collect()
}

/// What a planned task's body can name at the start of a line. Only Design and Decisions are read, the others end them
const FIELDS: &[&str] = &["Effort", "Files", "Interface", "Design", "Done when", "Check", "Tests", "Fuzz", "Decisions"];

/// In order. A field runs from its name at the start of a line to the next field or heading
pub fn fields(body: &str) -> Vec<(&'static str, String)> {
    let mut out: Vec<(&str, String)> = vec![];
    let mut open = false;
    for line in md(body) {
        let name = FIELDS.iter().copied().find(|n| !line.code && line.text.strip_prefix(n).is_some_and(|r| r.starts_with(':')));
        if let Some(name) = name {
            out.push((name, line.text[name.len() + 1..].trim().into()));
            open = true;
        } else if line.level > 1 {
            // One # is more likely a comment in an interface
            open = false;
        } else if let Some(field) = out.last_mut().filter(|_| open) {
            _ = write!(field.1, "\n{}", line.text);
        }
    }
    out.iter_mut().for_each(|f| f.1 = f.1.trim().into());
    out
}

pub fn field(body: &str, name: &str) -> String {
    fields(body).into_iter().find(|f| f.0 == name).map_or(String::new(), |f| f.1)
}

/// Whether the box is ticked, and its text
pub fn after_box(line: &str) -> Option<(bool, &str)> {
    let line = line.trim_start();
    let digits = line.len() - line.trim_start_matches(|c: char| c.is_ascii_digit()).len();
    let rest = line[digits..].strip_prefix(if digits > 0 { &['.'][..] } else { &['-', '*', '+'] })?.trim_start();
    let text = rest.strip_prefix("[ ]").or(rest.strip_prefix("[x]")).or(rest.strip_prefix("[X]")).filter(|t| t.starts_with(' '))?;
    Some((!rest.starts_with("[ ]"), text.trim_start()))
}

/// Where a path written in a task is on disk. None when that is not in the repo, links followed
pub fn inside(top: &Path, path: &str) -> Option<PathBuf> {
    if path.is_empty() || path.contains(|c: char| c.is_control() || c == '\\') || path.starts_with('~') || !Path::new(path).components().all(|c| matches!(c, Component::Normal(_) | Component::CurDir)) {
        return None;
    }
    let full = top.join(path);
    let there = full.ancestors().find(|p| p.symlink_metadata().is_ok())?.canonicalize().ok()?;
    there.starts_with(top.canonicalize().ok()?).then_some(full)
}

/// GitHub's anchor for a heading
pub fn anchor(heading: &str) -> String {
    let mut text = heading.trim_matches(['#', ' ']).to_string();
    while let Some((at, mid, end)) = text.find("](").and_then(|mid| Some((text[..mid].rfind('[')?, mid, mid + text[mid..].find(')')?))) {
        text = format!("{}{}{}", &text[..at], &text[at + 1..mid], &text[end + 1..]);
    }
    text.to_lowercase().chars().filter(|c| c.is_alphanumeric() || "_- ".contains(*c)).map(|c| if c == ' ' { '-' } else { c }).collect()
}

/// The section a link like `docs/design/world.md#factions` names, with its heading
pub fn section(top: &Path, link: &str) -> Result<String, String> {
    let (path, want) = link.split_once('#').unwrap_or((link, ""));
    let file = inside(top, path).ok_or(format!("Design: {link} is not a path in the repo"))?;
    if !file.is_file() {
        return Err(format!("Design: {link}: no such file"));
    }
    if want.is_empty() {
        return Err(format!("Design: {link} names no heading"));
    }
    let text = std::fs::read_to_string(&file).map_err(|e| format!("Design: {link}: {e}"))?;
    let lines = md(&text);
    let mut seen: HashMap<String, usize> = HashMap::new();
    for (n, line) in lines.iter().enumerate().filter(|l| l.1.level > 0) {
        let base = anchor(line.text);
        let nth = seen.entry(base.clone()).or_default();
        if want == if *nth == 0 { base } else { format!("{base}-{nth}") } {
            let end = (n + 1..lines.len()).find(|&e| (1..=line.level).contains(&lines[e].level)).unwrap_or(lines.len());
            return Ok(lines[n..end].iter().map(|l| l.text).collect::<Vec<_>>().join("\n").trim().into());
        }
        *nth += 1;
    }
    Err(format!("Design: {link}: no heading with that anchor"))
}

pub fn design(body: &str) -> Vec<String> {
    field(body, "Design").split([',', '\n']).map(|l| l.trim().trim_matches('`').into()).filter(|l: &String| !l.is_empty()).collect()
}
