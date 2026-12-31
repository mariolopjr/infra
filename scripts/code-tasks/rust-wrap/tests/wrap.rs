use kit::{width, wrap};

fn rows(text: &str, columns: usize) -> Vec<&str> {
    wrap(text, columns).into_iter().map(|r| &text[r]).collect()
}

#[test]
fn breaks_after_spaces() {
    assert_eq!(rows("the quick brown fox", 10), ["the quick ", "brown fox"]);
    assert_eq!(rows("the quick brown fox", 9), ["the quick ", "brown fox"]);
    assert_eq!(rows("aa bb cc", 2), ["aa ", "bb ", "cc"]);
    assert_eq!(rows("fits", 4), ["fits"]);
}

#[test]
fn spaces_hang_past_the_edge() {
    assert_eq!(rows("ab    cd", 3), ["ab    ", "cd"]);
    assert_eq!(rows("abc   ", 3), ["abc   "]);
    assert_eq!(rows("  ab cd", 5), ["  ab ", "cd"]);
    assert_eq!(rows("     ", 2), ["     "]);
}

#[test]
fn newlines() {
    assert_eq!(rows("", 5), [""]);
    assert_eq!(rows("\n", 5), ["", ""]);
    assert_eq!(rows("a\n\nb c\n", 2), ["a", "", "b ", "c", ""]);
    assert_eq!(wrap("a\nb", 9), [0..1, 2..3]);
}

#[test]
fn long_words_are_broken() {
    assert_eq!(rows("abcdefgh", 3), ["abc", "def", "gh"]);
    assert_eq!(rows("x abcdefgh y z", 4), ["x ", "abcd", "efgh ", "y z"]);
    assert_eq!(rows("x abcdefg y", 4), ["x ", "abcd", "efg ", "y"]);
    assert_eq!(rows("x abcdef y", 4), ["x ", "abcd", "ef y"]);
    assert_eq!(rows("  abcdef", 4), ["  ab", "cdef"]);
}

#[test]
fn wide_and_combining_characters() {
    assert_eq!(rows("日本語", 4), ["日本", "語"]);
    assert_eq!(rows("日本語", 5), ["日本", "語"]);
    assert_eq!(rows("日本", 1), ["日", "本"]);
    assert_eq!(rows("ae\u{301}b", 2), ["ae\u{301}", "b"]);
    assert_eq!(rows("ab", 0), ["a", "b"]);
}

#[test]
fn random_text_keeps_its_promises() {
    let mut seed = 3u64;
    let mut rand = move |n: usize| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) as usize % n
    };
    let letters = ["a", "b", " ", " ", "\n", "語", "e\u{301}", "c"];
    for _ in 0..20_000 {
        let text: String = (0..rand(24)).map(|_| letters[rand(letters.len())]).collect();
        let columns = 2 + rand(6);
        let ranges = wrap(&text, columns);
        let mut at = 0;
        for (i, r) in ranges.iter().enumerate() {
            if r.start != at {
                assert_eq!(&text[at..r.start], "\n", "{text:?} at {columns}: {ranges:?}");
            }
            let row = &text[r.clone()];
            assert!(!row.contains('\n'), "{text:?} at {columns}: {ranges:?}");
            let shown: usize = row.trim_end_matches(' ').chars().map(width).sum();
            assert!(shown <= columns, "{text:?} at {columns}: {ranges:?}");
            let continues = i > 0 && r.start == ranges[i - 1].end;
            if continues {
                assert!(!row.starts_with([' ', '\u{301}']), "{text:?} at {columns}: {ranges:?}");
                // The next piece really didn't fit in the row before
                let before = &text[ranges[i - 1].clone()];
                let word: usize = text[r.start..].split([' ', '\n']).next().unwrap().chars().map(width).sum();
                let used: usize = before.chars().map(width).sum();
                let first = row.chars().next().map_or(0, width);
                assert!(used + if before.ends_with(' ') { word } else { first } > columns, "{text:?} at {columns}: {ranges:?}");
            }
            at = r.end;
        }
        assert_eq!(at, text.len(), "{text:?} at {columns}: {ranges:?}");
    }
}
