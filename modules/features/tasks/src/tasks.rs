//! tasks: a task is one markdown file with front matter in the repo's `.tasks` folder. Made for agents: every answer is
//! short text that says what the next step needs, and nothing is asked. `--json` is for scripts.

use tasks::*;
use std::collections::{HashMap, HashSet};
use std::fmt::Write as _;
use std::io::{ErrorKind, IsTerminal, Read, Write as _};
use std::path::{Path, PathBuf};
use std::process::{exit, Command, Stdio};
use std::sync::OnceLock;
use std::time::{Duration, Instant};
use std::{env, fs, thread};

/// `show` leaves big sections out of a body longer than this, and all but the last notes
const LONG: usize = 8000;
const NOTES: usize = 3;

/// In the main checkout
const DIR: &str = ".tasks";

const HELP: &str = "tasks: the repo's tasks, one markdown file each in .tasks/. Works from any folder of the repo.

  tasks                            what is in progress and what can start
  tasks list [words] [--ready | --blocked] [--under id] [--parent id] [-s status] [-t type] [-p priority] [--tag t] [--no-tag t] [--all] [-q]
  tasks show id.. [--all]          tasks with their links. --all: old notes, big sections and closed children too
  tasks create \"title\" [-t type] [-s status] [-p priority] [--tag t] [--parent id] [--blocked-by id] [--blocking id] [-d text]
                                   prints the new id. -d - reads the body from stdin
  tasks create -                   several at once from stdin: `tasks help plan` shows how
  tasks start | done | drop id..   in-progress, completed, scrapped. Says what can start now
  tasks note id \"text\"             add to its log. Without text: from stdin
  tasks update id [the flags of create] [--title t] [--body-append text] [--body-replace-old a --body-replace-new b]
                                   [--remove-parent] [--remove-blocked-by id] [--remove-tag t]
  tasks delete -f id..  |  tasks check       every file and link

  tasks close milestone [--home id=where].. [--dry-run]        delete a finished milestone and its tasks
  tasks history words              deleted tasks, from git

  types: milestone > epic > feature > task, bug. status: todo in-progress completed scrapped draft
  priority: critical high normal low deferred. --json for scripts: list, show
";

const PLAN: &str = "A whole plan goes in at once. `id` names a task for the others, nothing is made when one is wrong, and each id is printed:

tasks create - <<'EOF'
---
id: store
title: <epic>
type: epic
parent: <milestone id>
---
<scope, finish line>
---
id: row
title: <task>
parent: store
---
<body>
---
title: <task>
parent: store
blocked_by: [row]
---
<body>
EOF

blocked_by only where one needs the other.
";

/// What each command takes: `=` wants a value, `|x` is the short form
const COMMANDS: &[(&str, &str)] = &[
    ("list", "json full all ready blocked quiet|q status|s= type|t= priority|p= tag= under= parent= no-tag="),
    ("show", "json all"),
    ("create", "status|s= type|t= priority|p= tag= parent= blocked-by= blocking= body|d="),
    ("update", "status|s= type|t= priority|p= tag= parent= blocked-by= blocking= body|d= title= body-append= body-replace-old= body-replace-new= remove-parent remove-blocked-by= remove-tag="),
    ("start", ""),
    ("done", ""),
    ("drop", ""),
    ("note", ""),
    ("delete", "force|f"),
    ("check", ""),
    ("close", "home= dry-run"),
    ("history", ""),
];

fn die(message: impl AsRef<str>) -> ! {
    eprintln!("Error: {}", message.as_ref());
    exit(1)
}

/// Whoever reads may have left: `tasks list | head`
fn say(text: &str) {
    if let Err(e) = std::io::stdout().write_all(text.as_bytes()) && e.kind() != ErrorKind::BrokenPipe {
        die(format!("stdout: {e}"));
    }
}

fn stdin() -> String {
    static TEXT: OnceLock<String> = OnceLock::new();
    let read = || {
        if std::io::stdin().is_terminal() {
            die("want the text on stdin, as in <<'EOF'");
        }
        let mut text = String::new();
        std::io::stdin().read_to_string(&mut text).unwrap_or_else(|e| die(format!("stdin: {e}")));
        if text.trim().is_empty() {
            die("stdin has no text");
        }
        text
    };
    TEXT.get_or_init(read).clone()
}

// --- Arguments

struct Args {
    words: Vec<String>,
    flags: Vec<(String, String)>,
}

impl Args {
    fn parse(command: &str, argv: &[String]) -> Args {
        let known = COMMANDS.iter().find(|c| c.0 == command).unwrap().1;
        let mut args = Args { words: vec![], flags: vec![] };
        let mut rest = argv.iter();
        while let Some(arg) = rest.next() {
            if arg == "--" {
                args.words.extend(rest.cloned());
                break;
            }
            if arg == "-" || !arg.starts_with('-') {
                args.words.push(arg.clone());
                continue;
            }
            let (name, given) = match arg.split_once('=') {
                Some((name, value)) => (name, Some(value.to_string())),
                None => (arg.as_str(), None),
            };
            let short = name.trim_start_matches('-');
            let found = known.split(' ').find_map(|k| {
                let (names, value) = (k.trim_end_matches('='), k.ends_with('='));
                let hit = if name.starts_with("--") { names.split('|').next() == Some(short) } else { names.split('|').nth(1) == Some(short) };
                hit.then(|| (names.split('|').next().unwrap(), value))
            });
            let Some((name, takes)) = found else {
                let all: Vec<_> = known.split(' ').filter(|k| !k.is_empty()).map(|k| format!("--{}", k.trim_end_matches('=').split('|').next().unwrap())).collect();
                die(format!("`tasks {command}` has no {name}. It takes: {}", if all.is_empty() { "no flags".into() } else { all.join(" ") }))
            };
            let value = if takes { given.or_else(|| rest.next().cloned()).unwrap_or_else(|| die(format!("--{name} needs a value"))) } else { String::new() };
            args.flags.push((name.into(), value));
        }
        args
    }
    fn has(&self, name: &str) -> bool {
        self.flags.iter().any(|f| f.0 == name)
    }
    fn get(&self, name: &str) -> Option<&str> {
        self.flags.iter().rev().find(|f| f.0 == name).map(|f| f.1.as_str())
    }
    /// Repeats add up, and one value can hold several
    fn all(&self, name: &str) -> Vec<String> {
        self.flags.iter().filter(|f| f.0 == name).flat_map(|f| split(&f.1)).collect()
    }
    /// The words as ids. zsh passes `$ids` as one word
    fn ids(&self) -> Vec<String> {
        let (mut ids, mut seen) = (self.words.iter().flat_map(|w| split(w)).collect::<Vec<_>>(), HashSet::new());
        // `id..` as the help writes it
        ids.iter_mut().for_each(|id| *id = id.trim_end_matches('.').into());
        ids.retain(|id| seen.insert(id.clone()));
        if ids.is_empty() {
            die("which task? Give an id");
        }
        ids
    }
    /// Whether the text comes from stdin
    fn piped(&self, command: &str) -> bool {
        match command {
            "note" => self.words.len() == 1 || self.words.get(1..).is_some_and(|w| w == ["-"]),
            "create" if self.words == ["-"] => true,
            _ => self.flags.iter().any(|f| f.1 == "-" && ["body", "body-append"].contains(&f.0.as_str())),
        }
    }
    fn body(&self) -> Option<String> {
        self.get("body").map(|text| if text == "-" { stdin() } else { text.into() })
    }
}

// --- The task folder

struct Store {
    /// The main checkout. Its tasks are the real ones: a branch has them as they were when it started
    top: PathBuf,
    /// The folder with the tasks
    root: PathBuf,
    tasks: Vec<Task>,
    index: HashMap<String, usize>,
    /// Files that are no task, and why
    broken: Vec<String>,
    /// Their ids
    lost: HashSet<String>,
    twice: Vec<String>,
    /// Held until the program ends
    _lock: Option<fs::File>,
}

impl Store {
    fn open(write: bool) -> Store {
        let (top, git) = main_checkout();
        let root = top.join(DIR);
        let mut store = Store { top, root, tasks: vec![], index: HashMap::new(), broken: vec![], lost: HashSet::new(), twice: vec![], _lock: write.then(|| lock(&git)) };
        store.load();
        store
    }

    /// New ids start like most of the others, or with the repo's name
    fn prefix(&self) -> String {
        let mut count: HashMap<&str, usize> = HashMap::new();
        for (prefix, _) in self.tasks.iter().filter_map(|t| t.id.rsplit_once('-')) {
            *count.entry(prefix).or_default() += 1;
        }
        let name = || self.top.file_name().unwrap_or_default().to_string_lossy().split(|c: char| !c.is_alphanumeric() && !"_.".contains(c)).filter(|p| !p.is_empty()).collect::<Vec<_>>().join("-");
        count.into_iter().max_by_key(|c| (c.1, c.0)).map_or_else(name, |c| c.0.into()) + "-"
    }

    fn load(&mut self) {
        let mut files = vec![];
        // Git keeps no empty folder
        if self.root.try_exists().unwrap_or_else(|e| die(format!("{}: {e}", self.root.display()))) {
            walk(&self.root, "", &mut files).unwrap_or_else(|e| die(format!("{}: {e}", self.root.display())));
        }
        files.sort();
        let root = &self.root;
        let one = |path: &String| {
            let bytes = fs::read(root.join(path));
            if bytes.as_ref().is_err_and(|e| e.kind() == ErrorKind::NotFound) {
                return None; // deleted since the folder was read
            }
            let text = bytes.map_err(|e| e.to_string()).and_then(|b| String::from_utf8(b).map_err(|_| "not UTF-8".into()));
            Some(text.and_then(|t| Task::parse(path, &t)).map_err(|e| (id_of(path), format!("{path}: {e}"))))
        };
        let all: Vec<_> = if files.len() < 64 { files.iter().filter_map(one).collect() } else {
            thread::scope(|s| {
                let parts: Vec<_> = files.chunks(files.len().div_ceil(8)).map(|part| s.spawn(move || part.iter().filter_map(one).collect::<Vec<_>>())).collect();
                parts.into_iter().flat_map(|p| p.join().unwrap()).collect()
            })
        };
        for task in all {
            match task {
                Ok(b) => self.push(b),
                Err((id, e)) => {
                    self.lost.insert(id);
                    self.broken.push(e);
                }
            }
        }
        for e in &self.broken {
            eprintln!("Skipped {e}");
        }
    }

    fn push(&mut self, b: Task) {
        if self.index.insert(b.id.clone(), self.tasks.len()).is_some() {
            self.twice.push(b.id.clone());
        }
        self.tasks.push(b);
    }

    fn try_find(&self, id: &str) -> Result<usize, String> {
        let long = self.prefix() + id;
        if let Some(&i) = self.index.get(id).or_else(|| self.index.get(&long)) {
            return Ok(i);
        }
        // One of another prefix, if it is the only one
        let mut short = (0..self.tasks.len()).filter(|&i| self.tasks[i].id.rsplit_once('-').is_some_and(|t| t.1 == id));
        if let (Some(i), None) = (short.next(), short.next()) {
            return Ok(i);
        }
        let near = self.tasks.iter().enumerate().find(|(_, b)| [id, &long].iter().any(|t| t.len() == b.id.len() && t.bytes().zip(b.id.bytes()).filter(|(x, y)| x != y).count() == 1));
        Err(format!("no task `{id}`{}", near.map_or(String::new(), |(i, _)| format!(". Did you mean {}", self.line(i, false)))))
    }
    fn find(&self, id: &str) -> usize {
        self.try_find(id).unwrap_or_else(|e| die(e))
    }
    /// Each task once, also when it is named twice
    fn named(&self, args: &Args) -> Vec<usize> {
        let mut seen = HashSet::new();
        args.ids().iter().map(|id| self.find(id)).filter(|i| seen.insert(*i)).collect()
    }
    fn exact(&self, id: &str) -> Option<usize> {
        self.index.get(id).copied()
    }

    /// Two files with one id: which one is meant?
    fn refuse_twice(&self, tasks: &[usize]) {
        if let Some(&i) = tasks.iter().find(|&&i| self.twice.contains(&self.tasks[i].id)) {
            die(format!("two files have the id {}. Take one away first", self.tasks[i].id));
        }
    }

    /// In this order: what gets an edge to a task goes before that task, so a stop halfway loses no edge
    fn save(&mut self, tasks: &[usize]) {
        let mut seen = HashSet::new();
        let order: Vec<_> = tasks.iter().copied().filter(|i| seen.insert(*i)).collect();
        self.refuse_twice(&order);
        fs::create_dir_all(&self.root).unwrap_or_else(|e| die(format!("{}: {e}", self.root.display())));
        for i in order {
            let file = self.root.join(&self.tasks[i].path);
            // Whole or not at all
            let new = file.with_extension("new");
            // Could be a link to somewhere else
            _ = fs::remove_file(&new);
            fs::write(&new, self.tasks[i].render()).and_then(|_| fs::rename(&new, &file)).unwrap_or_else(|e| die(format!("{}: {e}", file.display())));
        }
    }

    fn new_id(&self) -> String {
        let (mut random, prefix) = (fs::File::open("/dev/urandom").unwrap(), self.prefix());
        loop {
            let mut bytes = [0; 4];
            random.read_exact(&mut bytes).unwrap();
            let id = prefix.clone() + &bytes.iter().map(|b| b"0123456789abcdefghijklmnopqrstuvwxyz"[*b as usize % 36] as char).collect::<String>();
            if !self.index.contains_key(&id) {
                return id;
            }
        }
    }

    // --- Links

    /// The task itself, then what holds it
    fn chain(&self, i: usize) -> Vec<usize> {
        let mut out = vec![i];
        while let Some(up) = self.exact(&self.tasks[*out.last().unwrap()].parent).filter(|up| !out.contains(up)) {
            out.push(up);
        }
        out
    }
    fn children(&self, i: usize) -> Vec<usize> {
        self.sorted((0..self.tasks.len()).filter(|&c| c != i && self.tasks[c].parent == self.tasks[i].id).collect())
    }
    /// What this task waits for by itself or through what holds it
    fn after(&self, i: usize) -> Vec<&str> {
        let mut out = vec![];
        for up in self.chain(i) {
            // A milestone can wait for its own last task, and that holds none of its tasks up
            let holds = |id: &&String| up == i || self.exact(id).is_none_or(|w| !self.chain(w).contains(&up));
            out.extend(self.tasks[up].blocked_by.iter().filter(holds).map(String::as_str));
            // One that cannot be read may wait for anything
            out.extend(Some(self.tasks[up].parent.as_str()).filter(|p| self.lost.contains(*p)));
        }
        out
    }
    fn waits(&self, i: usize) -> Vec<&str> {
        self.after(i).into_iter().filter(|id| self.exact(id).map_or(self.lost.contains(*id), |w| !self.tasks[w].closed())).collect()
    }
    fn ready(&self, i: usize) -> bool {
        let b = &self.tasks[i];
        b.status == "todo" && !b.holds() && self.waits(i).is_empty() && self.children(i).iter().all(|&c| self.tasks[c].closed())
    }
    fn blocked(&self, i: usize) -> bool {
        !self.tasks[i].closed() && !self.waits(i).is_empty()
    }
    /// High priority first, then as planned
    fn sorted(&self, mut tasks: Vec<usize>) -> Vec<usize> {
        let rank = |b: &Task| PRIORITIES.iter().position(|p| *p == b.priority).unwrap_or(2);
        tasks.sort_by(|&x, &y| (rank(&self.tasks[x]), &self.tasks[x].created, &self.tasks[x].id).cmp(&(rank(&self.tasks[y]), &self.tasks[y].created, &self.tasks[y].id)));
        tasks
    }
    /// What is wrong with a task
    fn problems(&self, i: usize) -> Vec<String> {
        let b = &self.tasks[i];
        let mut out = vec![];
        if b.title.trim().is_empty() {
            out.push("it has no title".into());
        }
        for (what, value, list) in [("status", &b.status, STATUSES), ("type", &b.kind, TYPES), ("priority", &b.priority, PRIORITIES)] {
            if !list.contains(&value.as_str()) {
                out.push(format!("no {what} `{value}`. There is: {}", list.join(" ")));
            }
        }
        if !b.parent.is_empty() {
            let over = &TYPES[..match b.kind.as_str() { "milestone" => 0, "epic" => 1, "feature" => 2, _ => 3 }];
            match self.exact(&b.parent) {
                None => out.push(format!("its parent {} does not exist", b.parent)),
                Some(p) if !over.contains(&self.tasks[p].kind.as_str()) => out.push(format!("a {} cannot be under {}", b.kind, self.line(p, false))),
                Some(p) if self.chain(p).contains(&i) => out.push(format!("a circle of parents through {}", b.parent)),
                _ => {}
            }
        }
        for id in &b.blocked_by {
            match self.exact(id) {
                None => out.push(format!("it waits for {id}, which does not exist")),
                Some(w) if self.reaches(w, i) => out.push(format!("a circle: it waits for {id}, which waits for it")),
                _ => {}
            }
        }
        out
    }
    fn reaches(&self, from: usize, to: usize) -> bool {
        let (mut todo, mut seen) = (vec![from], HashSet::new());
        while let Some(i) = todo.pop() {
            if i == to {
                return true;
            }
            if seen.insert(i) {
                if self.tasks[i].closed() {
                    todo.extend(self.tasks[i].blocked_by.iter().filter_map(|id| self.exact(id)));
                    continue;
                }
                todo.extend(self.after(i).iter().filter_map(|id| self.exact(id)));
                // It is done when what is under it is
                todo.extend((0..self.tasks.len()).filter(|&c| self.tasks[c].parent == self.tasks[i].id));
            }
        }
        false
    }

    // --- What agents read

    /// `id [what is not usual] title`
    fn line(&self, i: usize, waits: bool) -> String {
        let b = &self.tasks[i];
        let mut notes: Vec<String> = [(&b.status, "todo"), (&b.kind, "task"), (&b.priority, "normal")].iter().filter(|(v, usual)| v != usual).map(|(v, _)| v.to_string()).collect();
        if waits && !b.closed() {
            let ids = self.waits(i);
            if !ids.is_empty() {
                notes.push(format!("after {}", ids.join(" ")));
            }
        }
        notes.extend(b.tags.iter().map(|t| format!("#{t}")));
        let notes = if notes.is_empty() { String::new() } else { format!(" [{}]", notes.join(", ")) };
        format!("{}{notes} {}", b.id, b.title.replace('\n', " "))
    }

    /// These tasks, each below what holds it. What was not asked for is in brackets
    fn tree(&self, picked: &HashSet<usize>) -> String {
        let need: HashSet<usize> = picked.iter().flat_map(|&i| self.chain(i)).collect();
        let top = need.iter().copied().filter(|&i| self.exact(&self.tasks[i].parent).is_none_or(|p| !need.contains(&p) || self.chain(p).contains(&i))).collect();
        self.sorted(top).into_iter().map(|i| self.branch(i, 0, &need, picked)).collect()
    }
    fn branch(&self, i: usize, depth: usize, need: &HashSet<usize>, picked: &HashSet<usize>) -> String {
        let line = self.line(i, picked.contains(&i));
        let mut out = format!("{}{}\n", "  ".repeat(depth), if picked.contains(&i) { line } else { format!("({line})") });
        if depth < 9 {
            self.children(i).into_iter().filter(|c| need.contains(c)).for_each(|c| out += &self.branch(c, depth + 1, need, picked));
        }
        out
    }

    fn json(&self, i: usize, body: bool) -> String {
        let b = &self.tasks[i];
        let mut out = String::from("{");
        for (key, value) in [("id", &b.id), ("path", &b.path), ("title", &b.title), ("status", &b.status), ("type", &b.kind), ("priority", &b.priority), ("created_at", &b.created), ("parent", &b.parent)] {
            if !value.is_empty() || key == "title" {
                _ = write!(out, "\"{key}\": {}, ", js(value));
            }
        }
        let blocking: Vec<_> = self.tasks.iter().filter(|o| o.blocked_by.contains(&b.id)).map(|o| o.id.clone()).collect();
        for (key, items) in [("tags", &b.tags), ("blocked_by", &b.blocked_by), ("blocking", &blocking)] {
            if !items.is_empty() {
                _ = write!(out, "\"{key}\": [{}], ", items.iter().map(|i| js(i)).collect::<Vec<_>>().join(", "));
            }
        }
        if body && !b.body.is_empty() {
            _ = write!(out, "\"body\": {}, ", js(&b.body));
        }
        out.trim_end_matches(", ").to_string() + "}"
    }

}

fn walk(root: &Path, dir: &str, out: &mut Vec<String>) -> std::io::Result<()> {
    for entry in fs::read_dir(root.join(dir))? {
        let entry = entry?;
        let Ok(name) = entry.file_name().into_string() else { continue };
        let path = if dir.is_empty() { name.clone() } else { format!("{dir}/{name}") };
        // A link is neither, so nothing outside the folder is read or written
        let kind = entry.file_type()?;
        if kind.is_dir() && !name.starts_with('.') {
            walk(root, &path, out)?;
        } else if kind.is_file() && name.ends_with(".md") {
            out.push(path);
        }
    }
    Ok(())
}

/// The main checkout of this repo, and the git folder that all its worktrees share
fn main_checkout() -> (PathBuf, PathBuf) {
    let here = env::current_dir().unwrap_or_else(|e| die(e.to_string()));
    let Some(top) = here.ancestors().find(|d| d.join(".git").exists()) else { die("no git repo here") };
    let dot = top.join(".git");
    let own = fs::read_to_string(&dot).ok().and_then(|t| Some(top.join(t.strip_prefix("gitdir:")?.trim())));
    let common = own.as_ref().and_then(|own| Some(own.join(fs::read_to_string(own.join("commondir")).ok()?.trim())));
    match common.and_then(|c| c.canonicalize().ok()) {
        Some(common) if common.ends_with(".git") => (common.parent().unwrap().into(), common),
        // A submodule has its git folder elsewhere too, but is no worktree
        _ => (top.into(), own.unwrap_or(dot)),
    }
}

/// One writer at a time in a repo and its worktrees. On the git folder itself: pi's sandbox lets nothing make a file there.
/// The kernel frees it when the holder ends, however it ends.
fn lock(folder: &Path) -> fs::File {
    let file = fs::File::open(folder).unwrap_or_else(|e| die(format!("{}: {e}", folder.display())));
    let end = Instant::now() + Duration::from_secs(60);
    while file.try_lock().is_err() {
        if Instant::now() > end {
            die("another `tasks` has been writing for a minute");
        }
        thread::sleep(Duration::from_millis(10));
    }
    file
}

// --- Reading commands

fn board(store: &Store) {
    let all = || 0..store.tasks.len();
    let busy: HashSet<_> = all().filter(|&i| store.tasks[i].status == "in-progress" && !store.tasks[i].holds()).collect();
    let ready = store.sorted(all().filter(|&i| store.ready(i)).collect());
    let mut out = String::new();
    if !busy.is_empty() {
        out = format!("In progress:\n{}\n", store.tree(&busy));
    }
    out += &if ready.is_empty() { "Nothing is ready to start.\n".into() } else { format!("Ready:\n{}", store.tree(&ready.iter().take(30).copied().collect())) };
    let blocked = all().filter(|&i| store.blocked(i) && !store.tasks[i].holds()).count();
    let drafts = all().filter(|&i| store.tasks[i].status == "draft").count();
    let more = [(ready.len().saturating_sub(30), "more can start: tasks list --ready"), (blocked, "more wait for others: tasks list --blocked"), (drafts, "drafts: tasks list -s draft")];
    let more: String = more.iter().filter(|m| m.0 > 0).map(|m| format!("{} {}\n", m.0, m.1)).collect();
    say(&if more.is_empty() { out } else { format!("{out}\n{more}") });
}

fn cmd_list(store: &Store, args: &Args) {
    let wants = |flag: &str, list: &[&str]| -> Vec<String> { args.all(flag).iter().map(|v| one_of(flag, v, list).unwrap_or_else(|e| die(e))).collect() };
    let (status, kind, priority) = (wants("status", STATUSES), wants("type", TYPES), wants("priority", PRIORITIES));
    let (tag, not_tag) = (args.all("tag"), args.all("no-tag"));
    let (under, parent) = (args.get("under").map(|id| store.find(id)), args.get("parent").map(|id| store.tasks[store.find(id)].id.clone()));
    let words: Vec<_> = args.words.iter().flat_map(|w| split(w)).map(|w| w.to_lowercase()).collect();
    let any = |list: &[String], value: &String| list.is_empty() || list.contains(value);
    let hits: Vec<usize> = (0..store.tasks.len()).filter(|&i| {
        let b = &store.tasks[i];
        let text = || format!("{} {}\n{}", b.id, b.title, b.body).to_lowercase();
        any(&status, &b.status) && any(&kind, &b.kind) && any(&priority, &b.priority)
            && (tag.is_empty() || b.tags.iter().any(|t| tag.contains(t)))
            && !b.tags.iter().any(|t| not_tag.contains(t))
            && under.is_none_or(|u| u != i && store.chain(i).contains(&u))
            && parent.as_ref().is_none_or(|p| *p == b.parent)
            && (!args.has("ready") || store.ready(i))
            && (!args.has("blocked") || store.blocked(i))
            && (words.is_empty() || { let text = text(); words.iter().all(|w| text.contains(w)) })
    }).collect();
    if args.has("json") {
        let rows: Vec<_> = store.sorted(hits).iter().map(|&i| store.json(i, args.has("full"))).collect();
        return say(&if rows.is_empty() { "[]\n".into() } else { format!("[{}]\n", rows.join(",\n ")) });
    }
    let hide = !args.has("all") && !status.iter().any(|s| s == "completed" || s == "scrapped");
    let (closed, open): (Vec<usize>, Vec<usize>) = hits.into_iter().partition(|&i| hide && store.tasks[i].closed());
    if args.has("quiet") {
        return say(&store.sorted(open).iter().map(|&i| format!("{}\n", store.tasks[i].id)).collect::<String>());
    }
    let hidden = if closed.is_empty() { String::new() } else { format!("{} closed: --all\n", closed.len()) };
    say(&if open.is_empty() { format!("Nothing matches.{}", if closed.is_empty() { "\n".into() } else { format!(" {hidden}") }) } else { store.tree(&open.into_iter().collect()) + &hidden });
}

fn cmd_show(store: &Store, args: &Args) {
    let tasks = store.named(args);
    if args.has("json") {
        let rows: Vec<_> = tasks.iter().map(|&i| store.json(i, true)).collect();
        return say(&if rows.len() == 1 { rows[0].clone() + "\n" } else { format!("[{}]\n", rows.join(",\n ")) });
    }
    let all = args.has("all");
    let show = |&i: &usize| {
        let b = &store.tasks[i];
        let mut out = store.line(i, false) + "\n";
        let mut link = |what: &str, id: &String| _ = writeln!(out, "{what}: {}", store.exact(id).map_or(format!("{id} (gone)"), |o| store.line(o, false)));
        if !b.parent.is_empty() {
            link("parent", &b.parent);
        }
        b.blocked_by.iter().for_each(|id| link("blocked by", id));
        store.tasks.iter().filter(|o| o.blocked_by.contains(&b.id)).for_each(|o| link("blocks", &o.id));
        let (open, closed): (HashSet<usize>, HashSet<usize>) = (0..store.tasks.len()).filter(|&c| c != i && store.chain(c).contains(&i)).partition(|&c| all || !store.tasks[c].closed());
        if !open.is_empty() || !closed.is_empty() {
            out += "children:\n";
            let need = open.iter().flat_map(|&c| store.chain(c)).collect();
            store.children(i).into_iter().filter(|c| HashSet::contains(&need, c)).for_each(|c| out += &store.branch(c, 1, &need, &open));
            if !closed.is_empty() {
                _ = writeln!(out, "  {} closed", closed.len());
            }
        }
        if !b.body.is_empty() {
            _ = writeln!(out, "\n{}", if all { b.body.clone() } else { short(&b.body, &b.id) });
        }
        out
    };
    say(&tasks.iter().map(show).collect::<Vec<_>>().join("\n---\n\n"));
}

/// A body without its old notes and, when it is long, without its big sections
fn short(body: &str, id: &str) -> String {
    let lines = md(body);
    let starts: Vec<usize> = std::iter::once(0).chain((1..lines.len()).filter(|&n| matches!(lines[n].level, 1 | 2))).collect();
    let (mut out, mut left) = (String::new(), vec![]);
    for (k, &from) in starts.iter().enumerate() {
        let part = &lines[from..*starts.get(k + 1).unwrap_or(&lines.len())];
        let mut text = part.iter().map(|l| l.text).collect::<Vec<_>>().join("\n") + "\n";
        if part[0].text.trim_end() == LOG {
            let notes: Vec<usize> = (0..part.len()).filter(|&n| part[n].text.starts_with("- ")).collect();
            if notes.len() > NOTES {
                let old = notes.len() - NOTES;
                text = format!("{LOG}\n({old} older: --all)\n{}\n", part[notes[old]..].iter().map(|l| l.text).collect::<Vec<_>>().join("\n"));
            }
        }
        if body.len() > LONG && k > 0 && out.len() + text.len() > LONG {
            left.push(format!("{} ({} KB)", part[0].text.trim_end(), text.len().div_ceil(1024)));
        } else {
            out += &text;
        }
    }
    let out = out.trim_end();
    if left.is_empty() { out.into() } else { format!("{out}\n\nLeft out: {}. See them: tasks show {id} --all", left.join(", ")) }
}

// --- Writing commands

const LOG: &str = "## Log";

/// From its heading to the next one
fn log(body: &str) -> Option<std::ops::Range<usize>> {
    let lines = md(body);
    let from = lines.iter().position(|l| l.level == 2 && l.text.trim_end() == LOG)?;
    Some(from..(from + 1..lines.len()).find(|&n| matches!(lines[n].level, 1 | 2)).unwrap_or(lines.len()))
}

/// Sets what the flags say. Links have to exist, everything else is checked by `problems`
fn change(store: &mut Store, i: usize, args: &Args) -> Result<Vec<usize>, String> {
    let mut also = vec![];
    let mut b = store.tasks[i].clone();
    for (flag, list, to) in [("status", STATUSES, &mut b.status), ("type", TYPES, &mut b.kind), ("priority", PRIORITIES, &mut b.priority)] {
        if let Some(value) = args.get(flag) {
            *to = one_of(flag, value, list)?;
        }
    }
    if let Some(title) = args.get("title") {
        b.title = title.into();
    }
    if let Some(body) = args.body() {
        if body.trim().is_empty() {
            return Err("the new body is empty".into());
        }
        let old = std::mem::replace(&mut b.body, trim(&body).into());
        if let Some(at) = log(&old).filter(|_| log(&b.body).is_none()) {
            b.body = format!("{}\n\n{}", b.body, trim(&old.split('\n').collect::<Vec<_>>()[at].join("\n")));
        }
    }
    if let Some(old) = args.get("body-replace-old") {
        let new = args.get("body-replace-new").ok_or("--body-replace-old needs --body-replace-new")?;
        match if old.is_empty() { 0 } else { b.body.matches(old).count() } {
            1 => b.body = b.body.replacen(old, new, 1),
            n => return Err(format!("--body-replace-old is in the body {n} times. It has to be there once")),
        }
    }
    if let Some(text) = args.get("body-append") {
        let text = if text == "-" { stdin() } else { text.into() };
        // A new section goes to the end, more text not into the log
        let lines: Vec<_> = b.body.split('\n').collect();
        let at = log(&b.body).filter(|_| !text.trim_start().starts_with('#')).map_or(lines.len(), |l| l.start);
        b.body = trim(&format!("{}\n\n{}\n\n{}", lines[..at].join("\n").trim_end(), trim(&text), lines[at..].join("\n"))).into();
    }
    b.tags.extend(args.all("tag"));
    let (mut seen, drop) = (HashSet::new(), args.all("remove-tag"));
    b.tags.retain(|t| !drop.contains(t) && seen.insert(t.clone()));
    let ids = |flag: &str| args.all(flag).iter().map(|id| store.try_find(id)).collect::<Result<Vec<_>, _>>();
    if args.has("remove-parent") || args.get("parent") == Some("") {
        b.parent.clear();
    } else if let Some(p) = args.get("parent") {
        b.parent = store.tasks[store.try_find(p)?].id.clone();
    }
    // A link to a task that is gone can still be taken off
    let full = |id: &String| store.try_find(id).map_or(id.clone(), |o| store.tasks[o].id.clone());
    let off: Vec<_> = args.all("remove-blocked-by").iter().map(full).collect();
    b.blocked_by.retain(|id| !off.contains(id));
    for o in ids("blocked-by")? {
        let id = &store.tasks[o].id;
        if !b.blocked_by.contains(id) {
            b.blocked_by.push(id.clone());
        }
    }
    let on = ids("blocking")?;
    let id = b.id.clone();
    store.tasks[i] = b;
    for o in on {
        if !store.tasks[o].blocked_by.contains(&id) {
            store.tasks[o].blocked_by.push(id.clone());
            also.push(o);
        }
    }
    also.push(i);
    Ok(also)
}

fn path(id: &str, title: &str) -> String {
    match slug(title) { s if s.is_empty() => format!("{id}.md"), s => format!("{id}--{s}.md") }
}

fn cmd_create(store: &mut Store, args: &Args) {
    if args.words == ["-"] {
        if !args.flags.is_empty() {
            die("`create -` takes no flags. Write --parent and so on in each task");
        }
        return create_all(store);
    }
    let title = args.words.join(" ");
    if title.trim().is_empty() {
        die("which title? tasks create \"title\"");
    }
    let id = store.new_id();
    let path = path(&id, &title);
    let new = Task { id: id.clone(), path, title, status: "todo".into(), kind: "task".into(), priority: "normal".into(), created: clock(0), ..Default::default() };
    store.push(new);
    let i = store.tasks.len() - 1;
    let write = change(store, i, args).unwrap_or_else(|e| die(e));
    if let Some(wrong) = write.iter().find_map(|&o| store.problems(o).into_iter().next().filter(|_| o == i)) {
        die(wrong);
    }
    store.save(&write);
    say(&format!("{id}\n"));
}

/// Several files in one text. All of them or none
fn create_all(store: &mut Store) {
    let text = stdin();
    let mut docs: Vec<String> = vec![];
    let mut inside = false;
    let marks = md(&text);
    let mut lines = text.lines().enumerate().peekable();
    let starts = |l: &&str| l.split_once(':').is_some_and(|(k, _)| ["id", "title", "status", "type", "priority", "parent", "tags", "blocked_by", "blocking"].contains(&k));
    while let Some((n, line)) = lines.next() {
        if line.trim_end() == "---" && !inside && lines.peek().is_some_and(|l| starts(&l.1)) {
            if marks[n].code {
                die(format!("task {} starts in a code block of the task before it", docs.len() + 1));
            }
            docs.push(String::new());
            inside = true;
        } else if line.trim_end() == "---" {
            inside = false;
        }
        match docs.last_mut() {
            Some(doc) => _ = writeln!(doc, "{line}"),
            None if line.trim().is_empty() => {}
            None => die(format!("the text has to start with a line ---, then title: and so on. It starts with `{line}`")),
        }
    }
    let first = store.tasks.len();
    let mut names: HashMap<String, String> = HashMap::new();
    let mut wrong = vec![];
    for (n, doc) in docs.iter().enumerate() {
        let mut b = Task::parse("new.md", doc).unwrap_or_else(|e| die(format!("task {}: {e}", n + 1)));
        b.id = store.new_id();
        if let Some(line) = b.body.lines().next().filter(starts) {
            wrong.push(format!("task {}: its body starts with `{line}`. A task needs --- above and below its fields", n + 1));
        }
        if md(&b.body).iter().skip_while(|l| l.code || l.text.trim_end() != "---").any(|l| !l.code && l.text.starts_with("title:")) {
            wrong.push(format!("task {}: another task is in its body. The line after --- has to be its id: or title:", n + 1));
        }
        let extra = std::mem::take(&mut b.extra);
        for line in extra.lines() {
            match line.split_once(':') {
                Some(("id", name)) if names.insert(name.trim().into(), b.id.clone()).is_none() => {}
                _ => wrong.push(format!("task {}: cannot use `{line}`{}", n + 1, if line.starts_with("blocking:") { ". Write blocked_by in the task that waits" } else { "" })),
            }
        }
        if b.status.is_empty() {
            b.status = "todo".into();
        }
        b.created = clock(n as i64);
        b.path = path(&b.id, &b.title);
        store.push(b);
    }
    let new: Vec<usize> = (first..store.tasks.len()).collect();
    for &i in &new {
        let real = |id: &String| names.get(id).cloned().or_else(|| store.try_find(id).ok().map(|o| store.tasks[o].id.clone())).unwrap_or(id.clone());
        let (parent, blocked_by) = (real(&store.tasks[i].parent), store.tasks[i].blocked_by.iter().map(real).collect());
        if !store.tasks[i].parent.is_empty() {
            store.tasks[i].parent = parent;
        }
        store.tasks[i].blocked_by = blocked_by;
    }
    for &i in &new {
        wrong.extend(store.problems(i).iter().map(|p| format!("task {} ({}): {p}", i - first + 1, store.tasks[i].title)));
    }
    if !wrong.is_empty() {
        die(format!("nothing was made.\n{}", wrong.join("\n")));
    }
    store.save(&new);
    say(&new.iter().map(|&i| format!("{} {}\n", store.tasks[i].id, store.tasks[i].title)).collect::<String>());
}

/// Changes tasks, refuses what would be wrong after, and says what that lets others do
fn cmd_update(store: &mut Store, args: &Args, status: Option<&str>) {
    let tasks = store.named(args);
    if status.is_none() && args.flags.is_empty() {
        die("nothing to change. `tasks help` lists the flags");
    }
    if tasks.len() > 1 && args.flags.iter().any(|f| f.0 == "title" || f.0.starts_with("body")) {
        die("a title or body goes to one task at a time");
    }
    let could: Vec<_> = (0..store.tasks.len()).filter(|&i| store.ready(i)).collect();
    let (mut write, mut out) = (vec![], String::new());
    for &i in &tasks {
        // Its new type may not hold what is under it
        let under = store.children(i);
        let before: Vec<_> = under.iter().chain([&i]).flat_map(|&o| store.problems(o)).collect();
        write.extend(change(store, i, args).unwrap_or_else(|e| die(e)));
        if let Some(status) = status {
            store.tasks[i].status = status.into();
        }
        for &o in write.iter().chain(&under) {
            if let Some(wrong) = store.problems(o).into_iter().find(|p| !before.contains(p) && (o == i || under.contains(&o) || p.contains("circle"))) {
                die(format!("{}: {wrong}", store.tasks[o].id));
            }
        }
    }
    store.save(&write);
    tasks.iter().for_each(|&i| _ = writeln!(out, "{} {}", store.tasks[i].id, if status.is_some() || args.has("status") { &store.tasks[i].status } else { "updated" }));
    let now = store.sorted((0..store.tasks.len()).filter(|&i| store.ready(i) && !could.contains(&i) && !tasks.contains(&i)).collect());
    now.iter().for_each(|&i| _ = writeln!(out, "now ready: {}", store.line(i, false)));
    let mut told = HashSet::new();
    for &i in tasks.iter().filter(|&&i| store.tasks[i].closed()) {
        if let Some(&up) = store.chain(i).get(1) && !store.tasks[up].closed() && (0..store.tasks.len()).all(|c| c == up || store.tasks[c].closed() || !store.chain(c).contains(&up)) && told.insert(up) {
            _ = writeln!(out, "nothing open is left under {}", store.line(up, false));
        }
    }
    say(&out);
}

fn cmd_note(store: &mut Store, args: &Args) {
    let i = store.find(args.words.first().unwrap_or_else(|| die("which task? tasks note id \"text\"")));
    let text = if args.piped("note") { stdin() } else { args.words[1..].join(" ") };
    let text = trim(&text).lines().map(|l| if l.is_empty() { l.into() } else { format!("  {l}") }).collect::<Vec<_>>().join("\n");
    if text.is_empty() {
        die("which text? tasks note id \"text\"");
    }
    let body = store.tasks[i].body.clone();
    let note = format!("- {}", text.trim_start());
    store.tasks[i].body = match log(&body) {
        None => trim(&format!("{body}\n\n{LOG}\n\n{note}")).into(),
        Some(mut log) => {
            let mut lines: Vec<_> = body.split('\n').collect();
            let last = log.rfind(|&n| !lines[n].trim().is_empty()).unwrap();
            lines.insert(last + 1, &note);
            lines.join("\n")
        }
    };
    store.save(&[i]);
    say(&format!("{} noted\n", store.tasks[i].id));
}

/// Takes tasks out, and the links to them
fn remove(store: &mut Store, going: &[usize], undo: &str) -> Vec<usize> {
    let ids: Vec<_> = going.iter().map(|&i| store.tasks[i].id.clone()).collect();
    let mut linked = vec![];
    for o in (0..store.tasks.len()).filter(|o| !going.contains(o)) {
        let b = &mut store.tasks[o];
        let links = |b: &Task| b.blocked_by.len() + usize::from(!b.parent.is_empty());
        let had = links(b);
        b.blocked_by.retain(|id| !ids.contains(id));
        if ids.contains(&b.parent) {
            b.parent.clear();
        }
        if links(b) < had {
            linked.push(o);
        }
    }
    store.refuse_twice(&[going, &linked].concat());
    // Files first: a stop halfway leaves a link to nothing, and never a task without its links
    for &i in going {
        let file = store.root.join(&store.tasks[i].path);
        fs::remove_file(&file).unwrap_or_else(|e| die(format!("{}: {e}{undo}", file.display())));
    }
    store.save(&linked);
    linked
}

fn cmd_delete(store: &mut Store, args: &Args) {
    let tasks = store.named(args);
    if !args.has("force") {
        die("`tasks delete` needs -f. To keep the task, drop it: tasks drop id");
    }
    remove(store, &tasks, "");
    say(&tasks.iter().map(|&i| format!("{} deleted\n", store.tasks[i].id)).collect::<String>());
}

fn cmd_check(store: &Store) {
    let mut out: Vec<_> = store.broken.iter().cloned().chain(store.twice.iter().map(|id| format!("{id}: two files have this id"))).collect();
    for (i, b) in store.tasks.iter().enumerate() {
        // Some describe the design here instead of naming where it is
        let links = if b.closed() { vec![] } else { design(&b.body) };
        let links = links.iter().filter(|l| l.split('#').next().unwrap().ends_with(".md"));
        out.extend(store.problems(i).into_iter().chain(links.filter_map(|l| section(&store.top, l).err())).map(|p| format!("{}: {p}", b.id)));
    }
    if out.is_empty() {
        return say(&format!("{} tasks, no problems\n", store.tasks.len()));
    }
    say(&(out.join("\n") + "\n"));
    exit(1)
}

// --- close and history: git keeps what is deleted

fn run(dir: &Path, args: &[&str], input: Option<&str>) -> (bool, Vec<u8>, String) {
    let mut git = Command::new("git").arg("-C").arg(dir).args(args).stdin(if input.is_some() { Stdio::piped() } else { Stdio::null() }).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().unwrap_or_else(|e| die(format!("git: {e}")));
    thread::scope(|s| {
        if let (Some(mut pipe), Some(text)) = (git.stdin.take(), input) {
            s.spawn(move || _ = pipe.write_all(text.as_bytes()));
        }
        let out = git.wait_with_output().unwrap_or_else(|e| die(format!("git: {e}")));
        (out.status.success(), out.stdout, String::from_utf8_lossy(&out.stderr).trim().into())
    })
}

fn git(dir: &Path, args: &[&str]) -> String {
    let (ok, out, err) = run(dir, args, None);
    if !ok {
        die(format!("git {}: {err}", args[0]));
    }
    String::from_utf8_lossy(&out).into()
}

fn decides(b: &Task) -> bool {
    let said = |f: &(&str, String)| f.0 == "Decisions" && !["", "none", "no", "n/a", "-"].contains(&f.1.to_lowercase().trim_end_matches('.'));
    let lines = md(&b.body);
    let section = lines.iter().position(|l| l.level > 0 && l.text.to_lowercase().split(|c: char| !c.is_alphanumeric()).any(|w| w == "decision" || w == "decisions"));
    b.tags.iter().any(|t| t == "decision")
        || fields(&b.body).iter().any(said)
        || section.is_some_and(|at| lines[at + 1..].iter().take_while(|l| l.level == 0 || l.level > lines[at].level).any(|l| !l.text.trim().is_empty()))
}

/// Why a decision is not kept there. It can go to a doc or a section of it, an open task, or a test
fn homeless(store: &Store, going: &[usize], home: &str) -> Option<String> {
    if home.trim().is_empty() {
        return Some("has no home".into());
    }
    if let Ok(o) = store.try_find(home) {
        let why = if going.contains(&o) { "goes too" } else if store.tasks[o].closed() { "is not open" } else { return None };
        return Some(format!("has the home {home}, which {why}"));
    }
    if home.contains(".md") {
        // Not one that goes too, and not one that git does not keep
        let path = home.split('#').next().unwrap();
        let kept = inside(&store.top, path).is_some() && !git(&store.top, &["ls-files", "--", &format!(":(literal){path}"), &format!(":(exclude,literal){DIR}")]).is_empty();
        return if !kept { Some(format!("has no home: {path} is no doc in git")) } else if home.contains('#') { section(&store.top, home).err().map(|e| format!("has no home: {e}")) } else { None };
    }
    // Tests are named suite/name or suite::name; the last part is what the code holds
    let name = home.rsplit(['/', ':']).next().unwrap();
    let found = !name.is_empty() && name != home && !home.contains(char::is_control) && run(&store.top, &["grep", "-qwF", "-e", name, "--", &format!(":(exclude,literal){DIR}")], None).0;
    (!found).then(|| format!("has no home: no doc, open task or test (suite/name) is named {home}"))
}

fn cmd_close(store: &mut Store, args: &Args) {
    let [ms] = store.named(args)[..] else { die("close takes one milestone") };
    let id = store.tasks[ms].id.clone();
    let top = store.top.clone();
    if store.tasks[ms].kind != "milestone" {
        die(format!("{id} is no milestone"));
    }
    let going: Vec<_> = (0..store.tasks.len()).filter(|&i| store.chain(i).contains(&ms)).collect();
    let paths: Vec<_> = going.iter().map(|&i| format!("{DIR}/{}", store.tasks[i].path)).collect();
    let tag = format!("{id}-closed");
    let homes: HashMap<String, &str> = args.flags.iter().filter(|f| f.0 == "home").map(|f| f.1.split_once('=').unwrap_or_else(|| die("--home wants id=where"))).map(|(b, at)| (store.try_find(b).map_or(b.into(), |i| store.tasks[i].id.clone()), at)).collect();

    let mut why = store.broken.clone();
    why.extend(store.twice.iter().map(|id| format!("two files have the id {id}")));
    if !going.iter().any(|&i| i != ms && store.tasks[i].status == "completed") {
        why.push(format!("{id} has nothing completed under it: nothing was built"));
    }
    for &i in &going {
        let b = &store.tasks[i];
        // What holds tasks is done when they are
        if i != ms && !b.closed() && store.children(i).is_empty() {
            why.push(format!("{} is {}: {}", b.id, b.status, b.title));
        }
        if b.status != "scrapped" {
            why.extend(md(&b.body).iter().filter(|l| !l.code && after_box(l.text).is_some_and(|b| !b.0)).map(|l| format!("{} has an unticked box: {}", b.id, l.text.trim())));
        }
        if decides(b) && let Some(p) = homeless(store, &going, homes.get(&b.id).unwrap_or(&"")) {
            why.push(format!("the decision in {} {p}", b.id));
        }
    }
    why.extend(homes.keys().filter(|h| !going.iter().any(|&i| store.tasks[i].id == **h)).map(|h| format!("--home names {h}, which is not under {id}")));
    // Git must have every file as it is now
    let specs: Vec<_> = paths.iter().map(|p| format!(":(top,literal){p}")).collect();
    let with = |first: &[&str]| -> String { git(&top, &first.iter().copied().chain(specs.iter().map(String::as_str)).collect::<Vec<_>>()) };
    let (kept, dirty) = (with(&["ls-files", "-z", "--"]), with(&["status", "--porcelain", "-z", "--no-renames", "--"]));
    why.extend(paths.iter().filter(|p| !kept.split('\0').any(|k| k == *p) || dirty.split('\0').any(|d| d.get(3..) == Some(p))).map(|p| format!("{p} is not committed as it is now")));
    if run(&top, &["show-ref", "--verify", "--quiet", &format!("refs/tags/{tag}")], None).0 {
        why.push(format!("the git tag {tag} exists already"));
    }
    if !why.is_empty() {
        die(format!("{id} stays.\n{}", why.join("\n")));
    }

    let mut grep: Vec<String> = ["grep", "-nIwF"].map(Into::into).to_vec();
    going.iter().for_each(|&i| grep.extend(["-e".into(), store.tasks[i].id.clone()]));
    grep.extend(["--".into(), ":(top)".into()]);
    grep.extend(paths.iter().map(|p| format!(":(top,exclude,literal){p}")));
    let mentions = String::from_utf8_lossy(&run(&top, &grep.iter().map(String::as_str).collect::<Vec<_>>(), None).1).to_string();
    let link = |l: &&str| l.starts_with(DIR) && l.splitn(3, ':').nth(2).and_then(|t| t.strip_prefix("    - ").or(t.strip_prefix("parent: "))).is_some_and(|id| going.iter().any(|&i| store.tasks[i].id == id.trim_matches(['\'', '"'])));
    let mentions: Vec<_> = mentions.lines().filter(|l| !link(l)).map(|l| format!("  {}\n", l.chars().take(200).collect::<String>())).collect();
    let mut out;
    if args.has("dry-run") {
        out = format!("Would tag {tag} and delete {} tasks:\n", going.len());
        going.iter().for_each(|&i| _ = writeln!(out, "  {} {}", store.tasks[i].id, store.tasks[i].title));
    } else {
        let built: String = store.sorted(going.clone()).iter().filter(|&&i| i != ms && store.tasks[i].status == "completed").map(|&i| format!("- {} ({})\n", store.tasks[i].title.replace('\n', " "), store.tasks[i].id)).collect();
        let (ok, _, err) = run(&top, &["tag", "--annotate", "--cleanup=verbatim", "--file=-", &tag], Some(&format!("{}\n\nWhat was built:\n{built}", store.tasks[ms].title)));
        if !ok {
            die(format!("git tag: {err}"));
        }
        let linked = remove(store, &going, &format!(".\nIt stopped halfway. To take it back: git tag -d {tag}; git checkout -- {DIR}"));
        out = format!("Tagged {tag} and deleted {} tasks. Nothing is committed yet\n", going.len());
        if !linked.is_empty() {
            _ = writeln!(out, "Links to them gone from: {}", linked.iter().map(|&i| store.tasks[i].id.as_str()).collect::<Vec<_>>().join(" "));
        }
    }
    if !mentions.is_empty() {
        out += &format!("Text that still names one:\n{}", mentions.concat());
    }
    say(&out);
}

fn cmd_history(store: &Store, args: &Args) {
    if args.words.is_empty() {
        die("which words? tasks history words");
    }
    let today = clock(0)[..10].to_string();
    // Newest first. A task that is there again is not history
    let mut gone: Vec<(String, String, String)> = git(&store.top, &["diff", "--name-only", "--diff-filter=D", "--no-renames", "-z", "HEAD", "--", DIR]).split('\0').filter(|p| !p.is_empty()).map(|p| ("HEAD".into(), today.clone(), p.into())).collect();
    let (mut rev, mut date) = (String::new(), String::new());
    for line in git(&store.top, &["-c", "core.quotePath=false", "log", "--full-history", "--diff-merges=first-parent", "--diff-filter=D", "--no-renames", "--name-only", "--format=%x01%H %cs", "--", DIR]).lines() {
        if let Some((hash, day)) = line.strip_prefix('\x01').and_then(|l| l.split_once(' ')) {
            (rev, date) = (format!("{hash}^"), day.into());
        } else if line.ends_with(".md") {
            gone.push((rev.clone(), date.clone(), line.into()));
        }
    }
    let mut seen = HashSet::new();
    gone.retain(|g| !g.2.contains(['"', '\n']) && store.exact(&id_of(&g.2)).is_none() && seen.insert(id_of(&g.2)));
    let names: String = gone.iter().map(|g| format!("{}:{}\n", g.0, g.2)).collect();
    let (_, out, _) = run(&store.top, &["cat-file", "--batch"], Some(&names));
    let mut rest = &out[..];
    let mut tasks = vec![];
    for (_, date, path) in &gone {
        let end = rest.iter().position(|b| *b == b'\n').unwrap_or_else(|| die("git cat-file ended early"));
        let size: usize = std::str::from_utf8(&rest[..end]).ok().and_then(|l| l.rsplit(' ').next()?.parse().ok()).unwrap_or_else(|| die(format!("git has no {path}")));
        let text = String::from_utf8_lossy(&rest[end + 1..end + 1 + size]).to_string();
        rest = &rest[end + size + 2..];
        // One from another time may not parse; its text still counts
        let b = Task::parse(path, &text).unwrap_or(Task { id: id_of(path), title: id_of(path), body: text, ..Default::default() });
        tasks.push((format!("{date} {} {} (closed then, may be out of date)\n", b.id, b.title.replace('\n', " ")), b));
    }
    let query = args.words.join(" ");
    if let Some((head, b)) = tasks.iter().find(|(_, b)| b.id == query || b.id.rsplit_once('-').is_some_and(|t| t.1 == query)) {
        return say(&format!("{head}\n{}\n", b.body));
    }
    let words: Vec<_> = split(&query.to_lowercase());
    let hits: String = tasks.iter().filter(|(_, b)| { let text = format!("{}\n{}", b.title, b.body).to_lowercase(); words.iter().all(|w| text.contains(w)) }).map(|(head, _)| head.as_str()).collect();
    if hits.is_empty() {
        die(format!("no deleted task has: {query}"));
    }
    say(&hits);
}

fn main() {
    let argv: Vec<String> = env::args_os().skip(1).map(|a| a.into_string().unwrap_or_else(|_| die("an argument is not UTF-8"))).collect();
    let Some(word) = argv.first() else { return board(&Store::open(false)) };
    let command = match word.as_str() {
        "add" | "new" => "create",
        "ls" | "find" | "search" => "list",
        "rm" => "delete",
        other => other,
    };
    if matches!(command, "help" | "--help" | "-h") || argv.get(1).is_some_and(|a| a == "--help" || a == "-h") {
        return say(if argv.iter().any(|a| a == "plan") { PLAN } else { HELP });
    }
    match command {
        "version" | "--version" => return say("tasks 1.0.0\n"),
        _ => {}
    }
    if !COMMANDS.iter().any(|c| c.0 == command) {
        die(format!("no command `{word}`. There is: {}", COMMANDS.iter().map(|c| c.0).collect::<Vec<_>>().join(" ")));
    }
    let args = Args::parse(command, &argv[1..]);
    let reads = matches!(command, "list" | "show" | "history" | "check") || args.has("dry-run");
    // Before the lock: whoever writes the text can take long
    if args.piped(command) {
        stdin();
    }
    let mut store = Store::open(!reads);
    match command {
        "list" => cmd_list(&store, &args),
        "show" => cmd_show(&store, &args),
        "create" => cmd_create(&mut store, &args),
        "update" => cmd_update(&mut store, &args, None),
        "start" => cmd_update(&mut store, &args, Some("in-progress")),
        "done" => cmd_update(&mut store, &args, Some("completed")),
        "drop" => cmd_update(&mut store, &args, Some("scrapped")),
        "note" => cmd_note(&mut store, &args),
        "delete" => cmd_delete(&mut store, &args),
        "check" => cmd_check(&store),
        "close" => cmd_close(&mut store, &args),
        _ => cmd_history(&store, &args),
    }
}
