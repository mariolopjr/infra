use kit::{Action, ErrorKind, Key, KeyCode, Keymap, Lookup, Modifiers, parse};

fn key(s: &str) -> Key {
    s.parse().unwrap_or_else(|_| panic!("{s} should be a key"))
}

fn find(map: &Keymap, keys: &str) -> String {
    let keys: Vec<Key> = keys.split(' ').map(key).collect();
    match map.lookup(&keys) {
        Lookup::Action(Action { name, argument: None }) => name.clone(),
        Lookup::Action(Action { name, argument: Some(a) }) => format!("{name}({a})"),
        Lookup::Pending => "...".into(),
        Lookup::None => "none".into(),
    }
}

fn good(source: &str) -> Keymap {
    let (map, errors) = parse(source);
    assert_eq!(errors, [], "{source}");
    map
}

fn errors(source: &str) -> Vec<(usize, ErrorKind)> {
    parse(source).1.into_iter().map(|e| (e.line, e.kind)).collect()
}

#[test]
fn keys() {
    let none = Modifiers::default();
    assert_eq!(key("a"), Key { modifiers: none, code: KeyCode::Char('a') });
    assert_eq!(key("F12"), Key { modifiers: none, code: KeyCode::F(12) });
    assert_eq!(key("Shift+CTRL+Up"), Key { modifiers: Modifiers { ctrl: true, shift: true, ..none }, code: KeyCode::Up });
    assert_eq!(key("ctrl++"), Key { modifiers: Modifiers { ctrl: true, ..none }, code: KeyCode::Char('+') });
    assert_eq!(key("+"), Key { modifiers: none, code: KeyCode::Char('+') });
    assert_eq!(key("A"), key("shift+a"));
    assert_eq!(key("ctrl+É"), key("shift+ctrl+é"));
    for bad in ["", "ctrl", "ctrl+", "f0", "f13", "f01", "ab", "ctrl+ctrl+a", "hyper+a", "a+b", "+a", "++", "ctrl+++"] {
        assert_eq!(bad.parse::<Key>(), Err(()), "{bad:?}");
    }
}

#[test]
fn bindings() {
    let map = good(
        "# my keys\n\n  bind ctrl+k ctrl+s save # both\nbind q quit\r\nbind CTRL+k o open \"a # \\\"b\\\" \\\\\"#x\nbind # comment-line\nbind g # g2\n",
    );
    assert_eq!(find(&map, "ctrl+k ctrl+s"), "save");
    assert_eq!(find(&map, "ctrl+k"), "...");
    assert_eq!(find(&map, "ctrl+k o"), "open(a # \"b\" \\)");
    assert_eq!(find(&map, "q"), "quit");
    assert_eq!(find(&map, "q q"), "none");
    assert_eq!(find(&map, "#"), "comment-line");
    assert_eq!(find(&map, "g #"), "g2");
    assert_eq!(find(&map, "x"), "none");
}

#[test]
fn rebinding_and_unbinding() {
    let map = good("bind a one\nbind a two \"\"\n");
    assert_eq!(find(&map, "a"), "two()");
    let map = good("bind a one\nunbind a\nbind a b two\n");
    assert_eq!(find(&map, "a"), "...");
    assert_eq!(errors("bind a one\nunbind a b\nunbind a\nunbind a"), [(2, ErrorKind::NotBound), (4, ErrorKind::NotBound)]);
}

#[test]
fn clashes_name_the_other_line() {
    let source = "bind a b one\nbind q quit\nbind a two\nbind q r three\nbind q quit-now\nbind q s four";
    assert_eq!(
        errors(source),
        [(3, ErrorKind::Clash { line: 1 }), (4, ErrorKind::Clash { line: 2 }), (6, ErrorKind::Clash { line: 5 })]
    );
    let (map, _) = parse(source);
    assert_eq!(find(&map, "a b"), "one");
    assert_eq!(find(&map, "q"), "quit-now");
}

#[test]
fn every_bad_line_is_reported() {
    use ErrorKind::*;
    let source = "bnd a x1\nbind\nbind ctrl+a\nbind hyper+a save\nbind a Save\nbind a save \"x\nbind a save \"\\n\"\n\
                  bind a save now\nunbind\nunbind a save\nbind save\nbind ok fine\nbind a save \"x\" \"y\"\nbind b fine";
    assert_eq!(
        errors(source),
        [
            (1, UnknownStatement("bnd".into())),
            (2, MissingKey),
            (3, MissingAction),
            (4, BadKey("hyper+a".into())),
            (5, BadAction("Save".into())),
            (6, BadString),
            (7, BadString),
            (8, Trailing("now".into())),
            (9, MissingKey),
            (10, Trailing("save".into())),
            (11, MissingKey),
            (12, MissingKey),
            (13, Trailing("\"y\"".into())),
        ]
    );
    assert_eq!(find(&parse(source).0, "b"), "fine");
}
