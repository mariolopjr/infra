use kit::{EditError, TextBuffer};

fn check(b: &TextBuffer) {
    let fresh = TextBuffer::new(b.text());
    assert_eq!(b.line_count(), fresh.line_count(), "{:?}", b.text());
    let lines: Vec<_> = b.text().split('\n').map(|l| l.strip_suffix('\r').unwrap_or(l)).collect();
    let last = lines.len() - 1;
    for (n, want) in lines.iter().enumerate() {
        // A "\r" at the very end is text, not a line ending
        let want = if n == last { b.text().rsplit('\n').next().unwrap() } else { want };
        assert_eq!(b.line(n), Some(want), "line {n} of {:?}", b.text());
    }
    assert_eq!(b.line(lines.len()), None);
}

#[test]
fn lines_without_their_endings() {
    let b = TextBuffer::new("a\r\nb\n\nc\r");
    check(&b);
    assert_eq!(b.line(0), Some("a"));
    assert_eq!(b.line(3), Some("c\r"));
}

#[test]
fn positions_count_characters() {
    let b = TextBuffer::new("né\nüb🦀x\n");
    let at = |s: &str| b.position(b.text().find(s).unwrap());
    assert_eq!(at("n"), Some((0, 0)));
    assert_eq!(at("\n"), Some((0, 2)));
    assert_eq!(at("ü"), Some((1, 0)));
    assert_eq!(at("x"), Some((1, 3)));
    assert_eq!(b.position(b.text().len()), Some((2, 0)));
    assert_eq!(b.position(b.text().len() + 1), None);
    assert_eq!(b.position(2), None, "inside é");
}

#[test]
fn edits_at_line_starts() {
    let mut b = TextBuffer::new("one\ntwo\nthree");
    b.replace(4, 4, "x\n").unwrap();
    check(&b);
    b.replace(3, 4, "").unwrap();
    check(&b);
    b.replace(0, 0, "\n").unwrap();
    check(&b);
    let end = b.text().len();
    b.replace(0, end, "").unwrap();
    check(&b);
    assert_eq!(b.line_count(), 1);
}

#[test]
fn bad_edits_change_nothing() {
    let mut b = TextBuffer::new("é\nb");
    assert_eq!(b.replace(1, 2, "x"), Err(EditError::NotACharBoundary));
    assert_eq!(b.replace(0, 1, "x"), Err(EditError::NotACharBoundary));
    assert_eq!(b.replace(3, 2, "x"), Err(EditError::OutOfBounds));
    assert_eq!(b.replace(0, 9, "x"), Err(EditError::OutOfBounds));
    assert_eq!(b.text(), "é\nb");
    check(&b);
}

#[test]
fn random_edits_match_a_fresh_buffer() {
    let mut seed = 7u64;
    let mut rand = move |n: usize| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) as usize % n
    };
    let pieces = ["", "a", "\n", "\r\n", "é", "x\ny", "\n\n", "🦀\r\nz", "long text"];
    for _ in 0..300 {
        let mut b = TextBuffer::new("ab\ncd\r\n\nef");
        for _ in 0..40 {
            let spots: Vec<_> = b.text().char_indices().map(|(i, _)| i).chain([b.text().len()]).collect();
            let i = rand(spots.len());
            let j = (i + rand(6)).min(spots.len() - 1);
            b.replace(spots[i], spots[j], pieces[rand(pieces.len())]).unwrap();
            check(&b);
        }
    }
}

#[test]
fn edits_stay_incremental() {
    let mut b = TextBuffer::new(&"line\n".repeat(10_000));
    for i in 0..1000 {
        b.replace(i * 7, i * 7 + 1, "q").unwrap();
    }
    assert!(b.scanned <= 3000, "scanned {} lines", b.scanned);
    check(&b);
}
