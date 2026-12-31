#!/usr/bin/env nu
# Check tasks: its files, each command, and its lock. Works in a temp folder.
# Usage: nu tasks-test.nu [--bin <tasks>] [section..]. Builds it when not given.

const HERE = path self .

def fail [what: string] {
  print -e $"FAIL: ($what)"
  "x" | save --append $env.FAILS
}

def expect [want: any, got: any, what: string] {
  if $want != $got {
    let w = ($want | to json -r | str substring 0..700)
    let g = ($got | to json -r | str substring 0..700)
    fail $"($what)\n  want ($w)\n  got  ($g)"
  }
}

def expect-has [text: string, part: string, what: string] {
  if not ($text | str contains $part) { fail $"($what): '($part)' not in '($text | str substring 0..700)'" }
}

def call [bin: string, dir: string, args: list<string>, input?: string] {
  cd $dir
  let r = ($input | default "" | ^$bin ...$args | complete)
  {code: $r.exit_code, out: $r.stdout, err: $r.stderr}
}

def --wrapped git [dir: string, ...args: string] { ^git -C $dir ...$args | complete | get stdout | str trim }

# Every task file by relative path, as text
def tree [dir: string] {
  cd $dir
  glob ".tasks/**/*.md" --no-dir | sort | each {|f| {name: ($f | path relative-to $env.PWD), text: (open --raw $f | decode utf-8)} }
}

# Text with the run's ids and clock taken out
def plain [ids: list<string>] {
  let text = $in
  let noid = ($ids | enumerate | reduce --fold $text {|it, acc| $acc | str replace --all $it.item $"@($it.index)" })
  $noid | str replace --all --regex '20\d\d-\d\d-\d\dT\d\d:\d\d:\d\dZ' 'NOW'
}

def new-repo [dir: string] {
  mkdir $"($dir)/.tasks"
  ^git -C $dir init --quiet
}

def commit [dir: string] {
  ^git -C $dir add -A
  ^git -C $dir commit --quiet --allow-empty -m x
}

def --wrapped mk [bin: string, dir: string, ...args: string] {
  call $bin $dir [create ...$args] | get out | str trim
}

def not-has [text: string, part: string, what: string] {
  if ($text | str contains $part) { fail $"($what): '($part)' in '($text | str substring 0..700)'" }
}

## Files

def test-files [new: string, tmp: string] {
  let dir = $"($tmp)/files/t"
  new-repo $dir
  let titles = ["plain" "with: colon" "it's \"quoted\"" "#hash" "- dash" "123" "1e3" "true" "null" "~" "2026-01-02" "12:30" "a #b" "ends:" "[x]" "{y}" "@at" "%p" "&a" "*b" "!c" "|d" ">e" "?f" "Ünï — 日本 🎉" "back\\slash" "tab\there" "a; rm -rf b > c && d $HOME `e`" "x: y #z 'q' \"r\""]
  for t in $titles {
    let id = (mk $new $dir "--" $t)
    expect $t (call $new $dir [show $id --json] | get out | from json | get title) "a title"
  }
  let id = (mk $new $dir "Body" -d "one\n\n---\n\ntitle: not a field\n\n    code\n")
  expect "one\n\n---\n\ntitle: not a field\n\n    code" (call $new $dir [show $id --json] | get out | from json | get body) "a body with a rule in it"

  # What a hand may have written
  let odd = [
    ["title: a # note\nstatus: todo\ntags: [x, 'y z']\nblocked_by: [t-a]\n" {title: a, tags: [x "y z"], blocked_by: [t-a]}]
    ["title: |-\n    two\n    lines\nstatus: todo\n" {title: "two\nlines"}]
    ["title: \"a\\tb \\u00e9\"\nstatus: todo\ntype:\npriority: ~\n" {title: "a\tb é", type: task, priority: normal}]
    ["title: 'it''s'\nstatus: todo\n" {title: "it's"}]
  ]
  for o in ($odd | enumerate) {
    $"---\n($o.item.0)---\n\nx\n" | save --raw $"($dir)/.tasks/t-odd($o.index).md"
    let b = (call $new $dir [show $"t-odd($o.index)" --json] | get out | from json)
    for k in ($o.item.1 | columns) { if $k != blocked_by { expect ($o.item.1 | get $k) ($b | get $k) $"odd file ($o.index), ($k)" } }
  }
  # A field it does not know stays, and the default priority goes
  "---\ntitle: Known\nstatus: todo\ntype: task\npriority: normal\nestimate: 3 # days\ncreated_at: 2026-01-02T03:04:05Z\n---\n\nbody\n" | save --raw $"($dir)/.tasks/t-abcd--known.md"
  call $new $dir [update t-abcd --tag x]
  expect "---\ntitle: Known\nstatus: todo\ntype: task\ntags:\n    - x\ncreated_at: 2026-01-02T03:04:05Z\nestimate: 3 # days\n---\n\nbody\n" (open --raw $"($dir)/.tasks/t-abcd--known.md" | decode utf-8) "a file after a write"
  let a = (mk $new $dir "Waits")
  mk $new $dir "Comes first" --blocking $a
  expect-has (open --raw (glob $"($dir)/.tasks/($a)--*.md" | first) | decode utf-8) "blocked_by:\n    - t-" "the edge is in the task that waits"

  # One bad file does not stop the others, and nothing touches it
  # Two files with one id: nothing is written, not even the links
  let x = (mk $new $dir "One of two")
  let y = (mk $new $dir "Linked" --blocked-by $x)
  ^cp (glob $"($dir)/.tasks/($x)--*.md" | first) $"($dir)/.tasks/($x)--again.md"
  let was = (tree $dir)
  for c in [[update $x -s completed] [delete -f $x] [update $y $x -p high]] {
    expect 1 (call $new $dir $c | get code) $"two files with one id: ($c.0)"
    expect $was (tree $dir) $"two files with one id: ($c.0) wrote"
  }
  rm $"($dir)/.tasks/($x)--again.md"

  "<<<<<<< HEAD\nx\n" | save --raw $"($dir)/.tasks/t-bad.md"
  let l = (call $new $dir [list])
  expect 0 $l.code "list with a bad file"
  expect-has $l.err "t-bad.md" "which says so"
  expect 1 (call $new $dir [check] | get code) "check with a bad file"
  # A link to it is still wanted when the task that holds it is written
  let to_bad = (mk $new $dir "Waits for the bad one")
  let p = (glob $"($dir)/.tasks/($to_bad)--*.md" | first)
  open --raw $p | decode utf-8 | str replace "\n---\n" "\nblocked_by:\n    - t-bad\n---\n" | save --raw --force $p
  call $new $dir [note $to_bad x]
  expect-has (open --raw $p | decode utf-8) "    - t-bad\n" "a link to a bad file stays"
  rm $"($dir)/.tasks/t-bad.md"
  "---\ntitle: outside\nstatus: todo\n---\n" | save --raw $"($tmp)/outside.md"
  ^ln -s $"($tmp)/outside.md" $"($dir)/.tasks/t-link--x.md"
  for c in [[update t-link -s completed] [delete -f t-link]] { expect 1 (call $new $dir $c | get code) "a linked file is no task" }
  expect-has (open --raw $"($tmp)/outside.md" | decode utf-8) "status: todo" "the file a link points to"
}

## What agents read

def test-read [new: string, tmp: string] {
  let dir = $"($tmp)/read/t"
  new-repo $dir
  let ms = (mk $new $dir "Phase one" -t milestone -s in-progress)
  let epic = (mk $new $dir "Epic" -t epic --parent $ms)
  let first = (mk $new $dir "Comes first" --parent $epic -p high)
  let second = (mk $new $dir "Comes second" --parent $epic --blocked-by $first -t bug --tag ui)
  let busy = (mk $new $dir "Being done" --parent $ms -s in-progress)
  let loose = (mk $new $dir "Loose end")
  let later = (mk $new $dir "Phase two" -t milestone --blocked-by $ms)
  let far = (mk $new $dir "Far away" --parent $later)
  let old = (mk $new $dir "Was done" --parent $epic -s completed)
  let ids = [$ms $epic $first $second $busy $loose $later $far $old]
  let out = {|a| let r = (call $new $dir $a); expect 0 $r.code $"($a): ($r.err)"; $r.out | plain $ids }

  expect "In progress:
(@0 [in-progress, milestone] Phase one)
  @4 [in-progress] Being done

Ready:
(@0 [in-progress, milestone] Phase one)
  (@1 [epic] Epic)
    @2 [high] Comes first
@5 Loose end

2 more wait for others: tasks list --blocked
" (do $out []) "tasks alone"
  expect "@0 [in-progress, milestone] Phase one
  @1 [epic] Epic
    @2 [high] Comes first
    @3 [bug, after @2, #ui] Comes second
  @4 [in-progress] Being done
@5 Loose end
@6 [milestone, after @0] Phase two
  @7 [after @0] Far away
1 closed: --all
" (do $out [list]) "list"
  expect [@2 @5] (do $out [list --ready -q] | lines) "ready: not a milestone or epic, and nothing open before it or what holds it"
  expect [@3 @6 @7] (do $out [list --blocked -q] | lines | sort) "blocked"
  expect [@2 @3] (do $out [list --under $ms -q -s todo -t "task,bug"] | lines) "under a milestone, at any depth"
  expect [@1 @4] (do $out [list --parent $ms -q] | lines) "directly under it"
  expect "(@0 [in-progress, milestone] Phase one)
  (@1 [epic] Epic)
    @3 [bug, after @2, #ui] Comes second
" (do $out [list second COMES]) "words, in any order and case"
  expect [@8] (do $out [list "was done" --all -q] | lines) "closed ones with --all"
  expect "Nothing matches. 1 closed: --all\n" (do $out [list was done]) "nothing open"
  expect [@3] (do $out [list --tag ui -q] | lines) "tag"
  let j = (do $out [list --json --under $ms] | from json)
  expect 5 ($j | length) "list --json has the closed ones too"
  expect [[@2] null] [($j | where id == "@3" | first | get blocked_by) ($j | first | get -o body)] "list --json"
  expect [@3] ($j | where id == "@2" | first | get blocking) "both ends of an edge in --json"
  expect [] (do $out [list --json --tag nosuch] | from json) "no match is an empty list"

  expect "@3 [bug, #ui] Comes second
parent: @1 [epic] Epic
blocked by: @2 [high] Comes first
" (do $out [show $second]) "show"
  expect-has (do $out [show $first]) "blocks: @3 [bug, #ui] Comes second" "show the other end"
  expect-has (do $out [show $ms]) "children:
  @1 [epic] Epic
    @2 [high] Comes first
    @3 [bug, after @2, #ui] Comes second
  @4 [in-progress] Being done
  1 closed" "show of a milestone"
  # A shell that does not split a variable, and an id without its prefix
  expect (do $out [show $first $second]) (do $out [show $"($first) ($second)"]) "two ids in one argument"
  expect (do $out [show $first]) (do $out [show ($first | str replace "t-" "")]) "id without the prefix"
  expect (do $out [show $first]) (do $out [show $"($first)..."]) "id with the help's dots"
  let typo = (call $new $dir [show $"($first | str substring 0..<-1)_"])
  expect [1 true] [$typo.code ($typo.err | str contains $first)] "a typo names the task that was meant"
  for c in [[list --redy] [list -s nosuch] [frobnicate] [show] [show t-none] [create] [update $first] [note $first]] {
    let r = (call $new $dir $c)
    expect [1 ""] [$r.code $r.out] $"refused: ($c | str join ' ')"
  }
  expect-has (call $new $dir [list --redy] | get err) "--ready" "a wrong flag names the right ones"
  expect {code: 0, out: "", err: ""} (^bash -c 'cd "$1" && "$0" list | true' $new $dir | complete | {code: $in.exit_code, out: $in.stdout, err: $in.stderr}) "a closed pipe"
  expect 1 (call $new $tmp [list] | get code) "no project"
  if (call $new $dir [help] | get out | str length) > 2400 { fail "the help is long" }

  # Long tasks: old notes and big sections wait for --all
  for i in 1..6 { call $new $dir [note $loose $"note ($i)"] }
  call $new $dir [note $loose] "two\nlines"
  let s = (do $out [show $loose])
  for x in ["## Log\n(4 older: --all)\n- note 5\n- note 6\n- two\n  lines\n"] { expect-has $s $x "show with a log" }
  expect-has (do $out [show $loose --all]) "## Log\n\n- note 1\n- note 2" "the whole log"
  call $new $dir [update $loose --body-append $"## Review\n\n('' | fill -c 'x' -w 9000)\n\n## After\n\nshort"]
  let s = (do $out [show $loose])
  not-has $s "xxxx" "show leaves a big section out"
  for x in ["## After\n\nshort" "Left out: ## Review (9 KB)" "--all"] { expect-has $s $x "show says what it left out" }
  call $new $dir [note $loose "the last"]
  expect-has (call $new $dir [show $loose --json] | get out | from json | get body) "  lines\n- the last\n\n## Review" "a note goes in the log, not at the end"
}

## What agents write

def test-write [new: string, tmp: string] {
  let dir = $"($tmp)/write/t"
  new-repo $dir
  let get = {|id| call $new $dir [show $id --json] | get out | from json }
  let ms = (mk $new $dir "Phase" -t milestone)
  let a = (call $new $dir [create "First: one" --parent $ms -p high --tag "ui,core" -d "-"] "the body\n")
  if $a.out !~ '^t-[a-z0-9]{4}\n$' { fail $"create prints the id alone: ($a.out)" }
  let a = ($a.out | str trim)
  let b = (mk $new $dir "Second" --parent $ms --blocked-by $a)
  let c = (mk $new $dir "Zero" --blocking $a)
  expect [$ms high [ui core] "the body" [$c]] (do $get $a | [$in.parent $in.priority $in.tags $in.body $in.blocked_by]) "create"
  expect 1 (glob $"($dir)/.tasks/($a)--first-one.md" | length) "the file is named after the title"
  expect $"($a) in-progress\n" (call $new $dir [start $a] | get out) "start"
  expect $"($c) completed\n" (call $new $dir [done $c] | get out) "done, with nothing new to start: it was started"
  expect $"($a) completed\nnow ready: ($b) Second\n" (call $new $dir [done $a] | get out) "done says what can start now"
  expect $"($b) scrapped\nnothing open is left under ($ms) [milestone] Phase\n" (call $new $dir [drop $b] | get out) "drop"
  expect $"($b) todo\n" (call $new $dir [update $b -s TODO] | get out) "update"
  expect $"($b) in-progress\n" (call $new $dir [update $b -s in_progress] | get out) "a status by a near name"
  expect $"($b) noted\n" (call $new $dir [note $b "seen it"] | get out) "note"
  expect "## Log\n\n- seen it" (do $get $b | get body) "the log"

  call $new $dir [update $b --title "New title" --body-append "more" --tag x --remove-blocked-by $a --remove-parent -t bug]
  expect ["New title" bug [x] null null] (do $get $b | [$in.title $in.type $in.tags $in.blocked_by? $in.parent?]) "update of everything"
  call $new $dir [update $b -d "- [ ] one\n- [ ] two" --remove-tag x]
  call $new $dir [update $b --body-replace-old "- [ ] two" --body-replace-new "- [x] two"]
  expect "- [ ] one\n- [x] two\n\n## Log\n\n- seen it" (do $get $b | get body) "replace"
  call $new $dir [update $b -d "-"] "from stdin\n"
  expect "from stdin\n\n## Log\n\n- seen it" (do $get $b | get body) "-d -"
  let was = (tree $dir)
  for x in [
    [update $b --body-replace-old gone --body-replace-new x] [update $b --body-replace-old "" --body-replace-new x] [update $b --blocked-by $b]
    [update $a --blocked-by t-none] [update $ms --parent $a] [update $b --parent $a] [create X --parent t-none] [create X -t nosuch] [delete $a] [create "../x" --status nosuch]
  ] {
    expect 1 (call $new $dir $x | get code) $"refused: ($x | str join ' ')"
    expect $was (tree $dir) $"left alone: ($x | str join ' ')"
  }
  for x in [[update $a $b -d "-"] [update $a $b --title x] [update $a -d "-"] [update $a --body-append "-"]] {
    expect 1 (call $new $dir $x | get code) $"refused: ($x | str join ' ')"
    expect $was (tree $dir) $"left alone: ($x | str join ' ')"
  }
  call $new $dir [update $b --blocked-by $a]
  expect-has (call $new $dir [update $a --blocked-by $b] | get err) "circle" "no circle of waits"
  expect 0 (call $new $dir [delete -f $a] | get code) "delete"
  expect null (do $get $b | get -o blocked_by) "links to it go"
  expect 0 (call $new $dir [check] | get code) "check"
  let dead = (mk $new $dir "Dead link" -d "Design: docs/design/none.md#x")
  expect [1 $"($dead): Design: docs/design/none.md#x: no such file\n"] (call $new $dir [check] | [$in.code $in.out]) "check finds a dead design link"
  call $new $dir [delete -f $dead]

  # A whole plan at once: `id` names a task for the others in the same text
  let plan = "---
id: e
title: Budget page
type: epic
parent: MS
---
Scope.
---
id: one
title: 'Store: one row'
parent: e
---
First.

---

After a rule.
---
title: Show it
parent: e
priority: high
blocked_by: [one, OTHER]
---
" | str replace MS $ms | str replace OTHER $b
  let was = (tree $dir)
  for bad in [["parent: e" "parent: nosuch" nosuch] ["title: Show it\n" "" title] ["type: epic" "type: epik" epik] ["blocked_by: [one" "blocked_by: [t-none" t-none] ["id: one" "id: one\nblocked_by: [one]" circle]] {
    let r = (call $new $dir [create "-"] ($plan | str replace $bad.0 $bad.1))
    expect [1 true] [$r.code ($r.err | str contains $bad.2)] $"a plan with ($bad.1): ($r.err)"
    expect $was (tree $dir) "a bad plan writes nothing"
  }
  let r = (call $new $dir [create "-"] $plan)
  expect 0 $r.code $"a plan: ($r.err)"
  let made = ($r.out | lines | parse "{id} {title}")
  expect ["Budget page" "Store: one row" "Show it"] $made.title "a plan prints each id"
  expect [$ms $made.0.id $made.0.id] ($made.id | each {|i| do $get $i | get parent }) "parents in a plan"
  expect [($made.1.id) $b] (do $get $made.2.id | get blocked_by) "waits in a plan"
  expect "First.\n\n---\n\nAfter a rule." (do $get $made.1.id | get body) "a body with a rule in a plan"

  # Nothing to set up: a repo's name starts its ids, until there are others
  let p = $"($tmp)/my.proj--x-"
  mkdir $p
  ^git -C $p init --quiet
  let id = (mk $new $p x)
  if $id !~ '^my\.proj-x-[a-z0-9]{4}$' { fail $"the prefix of a new project: ($id)" }
  expect 0 (call $new $p [show $id] | get code) "which finds its own"
  mv $"($p)/.tasks/($id)--x.md" $"($p)/.tasks/other-abcd--x.md"
  if (mk $new $p x) !~ '^other-' { fail "the prefix of the tasks that are there" }
  "---\ntitle: Foreign\nstatus: todo\ntype: task\n---\n" | save $"($p)/.tasks/a-zzzz--foreign.md"
  if (mk $new $p x) !~ '^other-' { fail "the prefix most of them have" }
  expect 0 (call $new $p [show abcd] | get code) "and a short id finds its task whatever the prefix"
}

def new-project [bin: string, dir: string] {
  new-repo $dir
  mkdir $"($dir)/src" $"($dir)/docs/design"
  "a\nfn end_turn() {}\nc\n" | save $"($dir)/src/turn.rs"
  "# World\n\nintro\n\n## Factions & `allies`\n\nFactions fight.\n\n```sh\n# not a heading\n```\n\n### Detail\n\nMore.\n\n## Next\n\nNot this.\n" | save $"($dir)/docs/design/world.md"
  commit $dir
}

def test-close [new: string, tmp: string] {
  let dir = $"($tmp)/close/t"
  new-project $new $dir
  let done = "Tests: chore\n\n## Definition of done\n- [x] b1: Given, when, then (test: `t/one`)\n"
  # Nobody has to keep the status of what only holds tasks
  let ms = (mk $new $dir "Phase one" -t milestone)
  let epic = (mk $new $dir "Epic" -t epic --parent $ms)
  let t1 = (mk $new $dir "Built it" --parent $epic -s completed -d $done)
  let t2 = (mk $new $dir "Decided it" --parent $epic -s completed -d "Decisions: blue, not red\n")
  let dec = (mk $new $dir "Which color" --parent $ms -s scrapped --tag decision)
  let open = (mk $new $dir "Later" -s todo --blocked-by $t1 -d $"See ($t2).")
  let keep = (mk $new $dir "Other phase" -t milestone)
  commit $dir
  let homes = {|h| $h | items {|id, where| [--home $"($id)=($where)"] } | flatten }
  let good = {$t2: "docs/design/world.md#factions--allies", $dec: $open}
  let was = (tree $dir)
  let refuse = {|what, part, h|
    let now = (tree $dir)
    let r = (call $new $dir [close $ms ...(do $homes $h)])
    expect 1 $r.code $"close refuses: ($what)"
    expect-has $r.err $part $"close says why: ($what)"
    expect $now (tree $dir) $"close left the tasks alone: ($what)"
    expect "" (git $dir tag) $"no tag: ($what)"
  }

  let none = (call $new $dir [close $ms])
  expect 1 $none.code "close without homes"
  for x in [$t2 $dec] { expect-has $none.err $x "close names each decision without a home" }
  for bad in [["docs/design/world.md#gone" "#gone"] ["docs/gone.md" "docs/gone.md"] ["../secret.md" "../secret.md"] ["no_such_test_name" "no_such_test_name"] ["turns/end_tur" "end_tur"] [$t1 $t1] ["" $t2]] {
    do $refuse $"home ($bad.0)" $bad.1 ($good | upsert $t2 $bad.0)
  }
  do $refuse "a home for a task not under it" "t-none" ($good | upsert "t-none" $open)

  call $new $dir [update $t1 -s in-progress]; commit $dir
  do $refuse "an open task" $t1 $good
  call $new $dir [update $t1 -s completed --body-replace-old "[x]" --body-replace-new "[ ]"]; commit $dir
  do $refuse "an unticked box" "b1" $good
  call $new $dir [update $t1 --body-replace-old "[ ]" --body-replace-new "[x]"]
  do $refuse "a task git does not have yet" $t1 $good
  commit $dir
  ^git -C $dir worktree add --quiet $"($tmp)/close-wt" -b wt
  expect ($was | length) (call $new $"($tmp)/close-wt" [list -q --all] | get out | lines | length) "a worktree"
  expect 1 (call $new $dir [close $epic ...(do $homes $good)] | get code) "close of an epic"
  expect 1 (call $new $dir [close $keep] | get code) "close of a milestone that never started"

  expect 0 (call $new $dir [close $ms ...(do $homes ($good | upsert $t2 "turns/end_turn")) --dry-run] | get code) "a test in the code is a home"

  # Its link would have to go, and rewriting it would lose the byte
  let odd = (glob $"($dir)/.tasks/($open)--*.md" | first)
  let text = (open --raw $odd | into binary)
  [$text 0x[ff 0a]] | bytes collect | save --raw --force $odd
  do $refuse "a linked task that is not UTF-8" "UTF-8" $good
  $text | save --raw --force $odd

  let now = (tree $dir)
  let dry = (call $new $dir [close $ms ...(do $homes $good) --dry-run])
  expect 0 $dry.code $"close --dry-run: ($dry.err)"
  for id in [$ms $epic $t1 $t2 $dec] { expect-has $dry.out $id "the dry run lists what goes" }
  expect [$now ""] [(tree $dir) (git $dir tag)] "the dry run changes nothing"

  let r = (call $new $dir [close $ms ...(do $homes $good)])
  expect 0 $r.code $"close: ($r.err)"
  expect ([$open $keep] | sort) (call $new $dir [list -q --all] | get out | lines | sort) "only the milestone's tasks go"
  expect null (call $new $dir [show $open --json] | get out | from json | get -o blocked_by) "links to them go"
  expect-has $r.out $"($t2)" "text that still names one is listed"
  expect-has $r.out $".tasks/($open)" "with its file"
  let tag = (git $dir cat-file tag $"($ms)-closed")
  expect-has $tag "Phase one" "the tag names the milestone"
  expect-has $tag "Built it" "the tag lists what was built"
  if ($tag | str contains "Which color") { fail "the tag lists a scrapped task" }
  expect 0 (call $new $dir [check] | get code) "no broken links after"

  # history, before and after the deletion is committed
  for when in [uncommitted committed] {
    let h = (call $new $dir [history blue red])
    expect 0 $h.code $"history ($when): ($h.err)"
    if ($h.out !~ $"^20\\d\\d-\\d\\d-\\d\\d .*($t2)") { fail $"history starts with the date: ($h.out)" }
    expect-has $h.out "out of date" "history warns"
    let one = (call $new $dir [history $t2])
    expect-has $one.out "Decisions: blue, not red" "history of an id shows the task"
    commit $dir
  }
  expect 1 (call $new $dir [history "no such words"] | get code) "history finds nothing"
  expect 1 (call $new $dir [history Later] | get code) "history skips tasks that exist"
  expect 1 (call $new $dir [close $ms] | get code) "close twice"
}

## What it tells agents

def test-help [new: string, tmp: string] {
  let dir = $"($tmp)/help/t"
  new-project $new $dir
  let ms = (mk $new $dir "Phase" -t milestone)
  let help = (call $new $dir [help plan] | get out)
  # Its example is a plan that works
  let plan = ($help | parse --regex "(?s)<<'EOF'\n(?<it>.*?)\nEOF\n" | get 0.it | str replace "<milestone id>" $ms)
  let made = (call $new $dir [create "-"] $plan)
  expect [0 3] [$made.code ($made.out | lines | length)] $"the example: ($made.err)"
  # From a worktree or a folder below, the main checkout's tasks
  commit $dir
  ^git -C $dir worktree add --quiet $"($tmp)/help/wt" -b wt
  mkdir $"($tmp)/help/wt/deep"
  let id = (mk $new $"($tmp)/help/wt/deep" "From below")
  expect [1 0] [(glob $"($dir)/.tasks/($id)--*" | length) (glob $"($tmp)/help/wt/.tasks/($id)--*" | length)] "one real copy"
  expect 1 (call $new $tmp [list] | get code) "no repo"
}

## What a cold review broke

def test-odd [new: string, tmp: string] {
  let F = "```"
  let get = {|dir, id| call $new $dir [show $id --json] | get out | from json }
  let put = {|dir, id, text| $text | save --raw --force $"($dir)/.tasks/($id)--x.md" }

  # Values
  let dir = $"($tmp)/odd/t"
  new-repo $dir
  for v in ["'Don't lose this'" "\"Fix\" the parser"] {
    do $put $dir t-q $"---\ntitle: ($v)\nstatus: todo\n---\n"
    expect 1 (call $new $dir [check] | get code) $"text after the quotes: ($v)"
    expect 1 (call $new $dir [note t-q x] | get code) "and nobody writes it"
  }
  do $put $dir t-q "---\ntitle: C\nstatus: completed\nstatus: in-progress\n---\n"
  expect-has (call $new $dir [check] | get out) "status is there twice" "a key twice, as a merge leaves it"
  do $put $dir t-q "---\r\ntitle: Win\r\nstatus: todo\r\n---\r\n\r\n## Definition of done\r\n- [ ] b1: Given\r\n"
  expect 0 (call $new $dir [note t-q x] | get code) "a file with Windows line ends"
  for t in ["0xAB" "0b101" "+.inf" "2026-01-02 12:30:00"] {
    let id = (mk $new $dir $t)
    expect-has (open --raw (glob $"($dir)/.tasks/($id)--*.md" | first) | decode utf-8) $"title: '($t)'" "a title others could read as a number or a date"
  }

  # What can start
  let ms = (mk $new $dir "Phase" -t milestone -s in-progress)
  let last = (mk $new $dir "Closeout" --parent $ms)
  let peer = (mk $new $dir "Peer" --parent $ms)
  call $new $dir [update $ms --blocked-by $last]
  let r = (call $new $dir [list --ready --under $ms -q] | get out | lines)
  expect [$last $peer] $r "a milestone that waits for its own last task does not hold that task up"
  let e1 = (mk $new $dir "E1" -t epic --parent $ms)
  let deep = (mk $new $dir "Deep" --parent $e1)
  call $new $dir [done $last $peer]
  not-has (call $new $dir [done $e1] | get out) "nothing open is left" "an open task below a closed epic is still open"
  do $put $dir t-bad "---\n<<<<<<< HEAD\ntitle: x\n---\n"
  "---\ntitle: Waits\nstatus: todo\nblocked_by:\n    - t-bad\n---\n" | save --raw $"($dir)/.tasks/t-wait--x.md"
  let r = (call $new $dir [list --ready -q] | get out | lines)
  if t-wait in $r { fail "a task that waits for an unreadable one is not ready" }
  expect-has (call $new $dir [list --blocked] | get out) "t-wait [after t-bad]" "it is blocked"
  rm $"($dir)/.tasks/t-bad--x.md"

  # create -
  let was = (tree $dir)
  for x in [
    ["---\ntitle: Child\n---\n" [--parent $ms] "--parent"] ["---\ntitle: First\nblocking: [$last]\n---\n" [] "blocked_by"]
    ["---\ntitle: One\n---\nbody\n---\nblocking: [t-x]\ntitle: Two\n---\n" [] "blocked_by"] ["---\ntitle: Aaa\n---\ntitle: Bbb\n---\ntitle: Ccc\n---\n" [] "task 1"]
    [$"---\ntitle: A\n---\n($F)\n---\ntitle: not a task\n---\n($F)\n" [] "code block"]
  ] {
    let r = (call $new $dir [create "-" ...$x.1] $x.0)
    expect [1 true] [$r.code ($r.err | str contains $x.2)] $"create - refuses: ($x.0) ($r.err)"
    expect $was (tree $dir) "and makes nothing"
  }

  # Notes
  let n = (mk $new $dir "Notes")
  call $new $dir [note $n] "Review 1\n\n## Verdict\n\nFix first.\n"
  call $new $dir [note $n "round 2"]
  expect "## Log\n\n- Review 1\n\n  ## Verdict\n\n  Fix first.\n- round 2" (do $get $dir $n | get body) "a heading in a note stays in it"
  expect 1 (call $new $dir [note $n ""] "from stdin" | get code) "an empty variable is no question to stdin"

  # A write goes to the task and nowhere else
  "precious" | save $"($tmp)/precious"
  let file = (glob $"($dir)/.tasks/($n)--*.md" | first)
  ^ln -s $"($tmp)/precious" ($file | str replace --regex 'md$' "new")
  call $new $dir [note $n "round 3"]
  expect ["precious" file] [(open $"($tmp)/precious") ($file | path type)] "a link in the way of a write"
  # One that waits for its text does not keep the others waiting
  let slow = (job spawn { ^bash -c 'cd "$1"; sleep 3 | "$0" note "$2"' $new $dir $n | complete })
  sleep 500ms
  let took = (timeit { call $new $dir [start $n] })
  if $took > 1sec { fail $"a writer waited for another's stdin: ($took)" }
  # A delete that fails leaves the links
  let a = (mk $new $dir "Locked in")
  let w = (mk $new $dir "Waits" --blocked-by $a)
  mkdir $"($dir)/.tasks/sub"
  mv (glob $"($dir)/.tasks/($a)--*.md" | first) $"($dir)/.tasks/sub/"
  ^chmod 555 $"($dir)/.tasks/sub"
  expect 1 (call $new $dir [delete -f $a] | get code) "delete in a folder it may not write"
  expect [$a] (do $get $dir $w | get blocked_by) "the link stays"
  ^chmod 755 $"($dir)/.tasks/sub"
  expect 0 (call $new $dir [delete -f $a $a] | get code) "delete with an id twice"

  # close
  let dir = $"($tmp)/odd-close/t"
  new-project $new $dir
  let ms = (mk $new $dir "Phase" -t milestone -s in-progress)
  let a = (mk $new $dir "One" --parent $ms -s completed)
  "ignored.md\n" | save $"($dir)/.gitignore"
  "x" | save $"($dir)/ignored.md"
  let own = $".tasks/(glob $"($dir)/.tasks/($a)--*.md" | first | path basename)"
  let refuse = {|body, part, home|
    if $body != "" { call $new $dir [update $a -d $body] }
    commit $dir
    let r = (call $new $dir [close $ms ...$home])
    expect [1 true ""] [$r.code ($r.err | str contains $part) (git $dir tag)] $"close refuses: ($body) ($home) ($r.err)"
  }
  do $refuse "## Decisions (red)\n\nBlue." "decision" []
  do $refuse "## Decision\n\nBlue." "decision" []
  do $refuse "Decisions: none\n\nDecisions: blue" "decision" []
  do $refuse "Decisions: blue" "no doc" [--home $"($a)=($own)"]
  do $refuse "Decisions: blue" "no doc" [--home $"($a)=ignored.md"]
  do $refuse $"($F)just check($F) passes.\n\n- [ ] b1: never" "unticked" []
  do $refuse "1. [ ] never" "unticked" []
  call $new $dir [update $a -d done]
  ^cp $"($dir)/($own)" $"($dir)/.tasks/($a)--again.md"
  do $refuse "" "two files" []
  rm $"($dir)/.tasks/($a)--again.md"
  let m = (mk $new $dir "Mentions" -d $"    - see ($a)")
  commit $dir
  expect-has (call $new $dir [close $ms --dry-run] | get out) $"see ($a)" "a mention in a list"

  # history around merges
  let dir = $"($tmp)/odd-history/t"
  new-repo $dir
  mk $new $dir "Keep"
  let g = (mk $new $dir "Gone" -d "v1")
  commit $dir
  ^git -C $dir checkout --quiet -b side
  let p = (mk $new $dir "Short life" -d "purple")
  commit $dir
  call $new $dir [delete -f $p $g]
  commit $dir
  ^git -C $dir checkout --quiet main
  call $new $dir [note $g "Decided: teal"]
  commit $dir
  ^git -C $dir merge --quiet --no-ff side -m merge | complete
  call $new $dir [delete -f $g]
  ^git -C $dir add -A
  ^git -C $dir commit --quiet -m merge
  for w in [purple teal] { expect 0 (call $new $dir [history $w] | get code) $"history ($w)" }
}

## What a second one broke

def test-edge [new: string, tmp: string] {
  let F = "```"
  let get = {|dir, id| call $new $dir [show $id --json] | get out | from json }
  let short = {|id| $id | split row "-" | last }

  # close: nothing goes that is not done, and no decision goes without a home
  let dir = $"($tmp)/edge-close/t"
  new-project $new $dir
  let ms = (mk $new $dir "Phase" -t milestone -s in-progress)
  let a = (mk $new $dir "One" --parent $ms -s completed)
  let b = (mk $new $dir "Two" --parent $ms -s completed)
  let old = (mk $new $dir "Closed before" -s completed)
  let refuse = {|body, part, home|
    call $new $dir [update $a -d $body]
    commit $dir
    let r = (call $new $dir [close $ms ...$home])
    expect [1 true ""] [$r.code ($r.err | str contains $part) (git $dir tag)] $"close refuses: ($body) ($home) ($r.err)"
  }
  for body in [$"Steps:\n- ($F)sh\n  make\n  ($F)" $"1. ($F)\n   make\n   ($F)" $"  - ($F)\n  make\n  ($F)" $"~~~\n($F)\n~~~" $"never closed:\n($F)"] {
    do $refuse $"($body)\n\n## Definition of done\n- [ ] never done" "unticked" []
  }
  do $refuse "Decisions: blue" "goes too" [--home $"($a)=(do $short $b)"]
  do $refuse "Decisions: blue" "is not open" [--home $"($a)=($old)"]
  do $refuse "Decisions: blue" "no doc" [--home $"($a)=the"]
  call $new $dir [update $a -d "Fine."]
  commit $dir
  "---\nbroken\n" | save $"($dir)/.tasks/t-bad.md"
  expect-has (call $new $dir [close $ms] | get err) "t-bad.md" "close with a file it cannot read"
  rm $"($dir)/.tasks/t-bad.md"
  let late = (mk $new $dir "Three" --parent $ms -s completed)
  expect-has (call $new $dir [close $ms] | get err) "not committed" "close with a file git does not have"
  mkdir $"($dir)/.tasks/sub"
  mv (glob $"($dir)/.tasks/($late)--*.md" | first) $"($dir)/.tasks/sub/"
  commit $dir
  ^chmod 555 $"($dir)/.tasks/sub"
  let r = (call $new $dir [close $ms])
  ^chmod 755 $"($dir)/.tasks/sub"
  expect [1 true] [$r.code ($r.err | str contains $"git tag -d ($ms)-closed")] $"a close that stops halfway says the way back: ($r.err)"
  expect-has (do { ^git -C $dir checkout -- .tasks; call $new $dir [close $ms] } | get err) "exists already" "the tag of an earlier close"
  git $dir tag -d $"($ms)-closed"
  expect 0 (call $new $dir [close $ms] | get code) "and then it works"

  # An id is one word, whatever the folder is called
  let dir = $"($tmp)/edge-name/my ~repo"
  new-repo $dir
  let a = (mk $new $dir "Tag")
  expect true ($a =~ '^my-repo-[0-9a-z]{4}$') $"an id is one word: ($a)"

  # Links
  let dir = $"($tmp)/edge-links/t"
  new-repo $dir
  let e1 = (mk $new $dir "E1" -t epic)
  let e2 = (mk $new $dir "E2" -t epic)
  let a1 = (mk $new $dir "A1" --parent $e1)
  let b1 = (mk $new $dir "B1" --parent $e2 --blocked-by $a1)
  expect 0 (call $new $dir [check] | get code) "no circle yet"
  call $new $dir [update $e1 --blocked-by $b1]
  expect-has (call $new $dir [check] | get out) "a circle" "a circle through what holds a task"
  call $new $dir [done $a1 $b1]
  expect 0 (call $new $dir [check] | get code) "what is done holds nothing up"
  call $new $dir [update $a1 $b1 -s todo]
  call $new $dir [update $e1 --remove-blocked-by $b1]
  expect-has (call $new $dir [update $a1 --blocked-by $e1] | get err) "a circle" "a task that waits for its own epic"
  expect-has (call $new $dir [update $b1 --blocking $a1] | get err) "a circle" "a circle through --blocking"
  let f = (mk $new $dir "F" -t feature --parent $e1)
  expect-has (call $new $dir [update $e1 -t task] | get err) "cannot be under" "a type that what is under it cannot have"
  expect [$a1] (call $new $dir [list --ready -q] | get out | lines | where $it in [$a1 $b1]) "what can start"
  call $new $dir [update $e1 --blocked-by $f]
  let up = (mk $new $dir "Parent task" -t feature)
  let down = (mk $new $dir "Child" --parent $up)
  expect [$down] (call $new $dir [list --ready -q] | get out | lines | where $it in [$up $down]) "one with open children waits for them"
  let e3 = (glob $"($dir)/.tasks/($e2)--*.md" | first)
  let text = (open --raw $e3 | decode utf-8)
  call $new $dir [update $b1 --remove-blocked-by $a1]
  $text | str replace "title: E2" "title: 'E2" | save --raw --force $e3
  not-has (call $new $dir [list --ready -q] | get out) $b1 "a task under an epic it cannot read"
  $text | save --raw --force $e3
  call $new $dir [delete -f $up (do $short $up)]
  expect [null 0] [(do $get $dir $down | get -o parent) (call $new $dir [check] | get code)] "a task named twice goes once, and links to it go"
  call $new $dir [create "Hold" --tag needs-owner]
  not-has (call $new $dir [list --no-tag needs-owner] | get out) "Hold" "--no-tag"

  # Text
  let r = (call $new $dir [create "-"] "---\ntitle: A\n---\nbody a\n\n---\n\ntitle: B\n---\nbody b\n")
  expect [1 true] [$r.code ($r.err | str contains "another task")] $"a task in the body of the one before: ($r.err)"
  let id = (mk $new $dir "\u{a0}\"Fix\" the parser")
  expect "\u{a0}\"Fix\" the parser" (do $get $dir $id | get title) "a title that starts with a no-break space"
  let id = (mk $new $dir "Log" -d "text")
  for n in 1..5 { call $new $dir [note $id $"note ($n)"] }
  call $new $dir [update $id --body-append "more text"]
  expect-has (do $get $dir $id | get body) "text\n\nmore text\n\n## Log" "what is added goes above the log"
  call $new $dir [update $id --body-append "## Review\n\nfine"]
  expect true (do $get $dir $id | get body | str ends-with "- note 5\n\n## Review\n\nfine") "a new section goes below it"
  call $new $dir [update $id -d "new text"]
  expect "new text\n\n## Log\n\n- note 1\n- note 2\n- note 3\n- note 4\n- note 5" (do $get $dir $id | get body) "a new body keeps the log"
  expect 1 (call $new $dir [update $id -d ""] | get code) "an empty body"
  let r = (call $new $dir [note $id Fix the -h flag])
  expect 1 $r.code "a flag in a note without quotes is not a call for help"
  commit $dir
  call $new $dir [delete -f $id]
  expect-has (call $new $dir [history (do $short $id)] | get out) "note 5" "history by the short id"
}

def test-lock [new: string, tmp: string] {
  let dir = $"($tmp)/lock/t"
  new-repo $dir
  let id = (mk $new $dir "Shared")
  let notes = (mk $new $dir "Notes")
  commit $dir
  # Writers from the main checkout and a linked worktree's own copy share the lock
  ^git -C $dir worktree add --quiet $"($tmp)/lock-wt" -b wt
  let codes = (1..24 | par-each --threads 12 {|i|
    if $i > 16 { call $new $dir [note $notes $"line-($i)."] } else { call $new $dir [update $id --body-append $"line-($i)." --tag $"t($i)"] }
  } | get code | uniq)
  expect [0] $codes "every writer succeeds"
  let b = (call $new $dir [show $id --json] | get out | from json)
  let n = (1..16 | where {|i| ($b.body | str contains $"line-($i).") and $"t($i)" in $b.tags } | length)
  expect 16 $n "no write is lost"
  let b = (call $new $dir [show $notes --json] | get out | from json)
  expect 8 (17..24 | where {|i| $b.body | str contains $"line-($i)." } | length) "no note is lost"
  # pi's sandbox lets nothing write in .git
  expect [] (glob $"($dir)/.git/**/*{tasks,lock}*" --no-dir) "no file in the shared git folder"
  expect [] (glob $"($tmp)/lock-wt/**/*.lock") "none in the worktree"

  let hold = (job spawn { ^flock $"($dir)/.git" sleep 2 })
  sleep 500ms
  let t = (timeit { call $new $"($tmp)/lock-wt" [create "From a worktree"] })
  if $t < 1sec { fail $"a worktree's write did not wait for the lock: ($t)" }
  let read = (timeit { call $new $dir [list --json] })
  if $read > 1sec { fail "a read waited for the lock" }
}

def main [--bin: string, ...only: string] {
  let root = (^git -C $HERE rev-parse --show-toplevel | str trim)
  let new = ($bin | default { $"(^nix build --no-link --print-out-paths $"($root)#tasks" | str trim)/bin/tasks" } | path expand)

  let tmp = (^mktemp -d | str trim | path expand)
  $env.FAILS = $"($tmp)/fails"
  $env.GIT_CONFIG_GLOBAL = $"($tmp)/gitconfig"
  "[user]\nname = test\nemail = test@example.invalid\n[init]\ndefaultBranch = main\n" | save $env.GIT_CONFIG_GLOBAL
  for t in [
    [files { test-files $new $tmp }]
    [read { test-read $new $tmp }]
    [write { test-write $new $tmp }]
    [close { test-close $new $tmp }]
    [help { test-help $new $tmp }]
    [odd { test-odd $new $tmp }]
    [edge { test-edge $new $tmp }]
    [lock { test-lock $new $tmp }]
  ] {
    if ($only | is-not-empty) and $t.0 not-in $only { continue }
    print $t.0
    try { do $t.1 } catch {|e| fail $"($t.0) stopped: ($e.msg) ($e.rendered? | default '')" }
  }
  let fails = (if ($env.FAILS | path exists) { open --raw $env.FAILS | str length } else { 0 })
  rm -rf $tmp
  if $fails > 0 { print -e $"tasks-test: ($fails) failed"; exit 1 }
  print "tasks-test: ok"
}
