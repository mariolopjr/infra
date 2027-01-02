#!/usr/bin/env python3
"""weekly-review-test.py: the weekly review in a home of its own, with made-up sessions and a made-up claude."""
import datetime, json, os, pathlib, subprocess, sys, tempfile

SCRIPT = pathlib.Path(__file__).with_name("weekly-review.py")
NOW = datetime.datetime.now(datetime.timezone.utc)
failed = 0


def check(name, ok, seen=""):
    global failed
    failed += not ok
    print("ok  " if ok else "FAIL", name, "" if ok else f"\n     {str(seen)[:1500]}")


temp = tempfile.TemporaryDirectory()
home = pathlib.Path(temp.name).resolve()
infra, claude, setup = home / ".config/infra", home / ".claude", "modules/features/claude"
env = {"HOME": str(home), "PATH": f"{home}/bin:{os.environ['PATH']}", "GIT_CONFIG_GLOBAL": str(home / "gitconfig"), "GIT_CONFIG_NOSYSTEM": "1"}
(home / "gitconfig").write_text("[user]\n\tname = Test\n\temail = test@example.com\n[init]\n\tdefaultBranch = main\n")


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def git(*args):
    return subprocess.run(["git", "-C", infra, *args], env=env, check=True, capture_output=True, text=True).stdout.strip()


def ago(days=1):
    return (NOW - datetime.timedelta(days=days)).isoformat().replace("+00:00", "Z")


def said(session, uuid, text, days=1, kind="human"):
    return {"type": "user", "uuid": uuid, "sessionId": session, "timestamp": ago(days), "origin": {"kind": kind}, "message": {"role": "user", "content": text}}


def call(session, n, tool, args, result, error=True, days=1, side=False):
    use = {"type": "tool_use", "id": f"toolu_{n}", "name": tool, "input": args}
    back = {"type": "tool_result", "tool_use_id": f"toolu_{n}", "is_error": error, "content": result}
    return [
        {"type": kind, "uuid": f"{kind}{n}", "sessionId": session, "isSidechain": side, "timestamp": ago(days), "message": {"role": kind, "content": [c]}}
        for kind, c in (("assistant", use), ("user", back))
    ]


def lines(path, entries):
    write(path, "".join(json.dumps(e) + "\n" for e in entries))


# main has an older text than the one in use, which is that of the branch `work`
subprocess.run(["git", "init", "-q", infra], env=env, check=True)
write(infra / setup / "CLAUDE.md", "# Rules\n\n- Old rule\n")
git("add", "-A"), git("commit", "-qm", "one")
git("switch", "-qc", "work")
rules = "# Rules\n\n- Read a log with `tail`\n- Be kind and be patient with everyone\n- Twice\n- Twice\n"
write(infra / setup / "CLAUDE.md", rules)
write(infra / setup / "agents/coder.md", "Build it.\n")
write(infra / "modules/features/pi/box.py", "safe = True\n")
git("add", "-A"), git("commit", "-qm", "two")
git("switch", "-q", "main")
write(claude / "CLAUDE.md", rules)
write(claude / "agents/coder.md", "Build it.\n")

secret = "sk-ant-api03-" + "a1B2" * 12
a = [
    said("aaaa1111", "h1", "stop using tail on a pipe"),
    said("aaaa1111", "h2", "again the pipe, the exit code is lost"),
    said("aaaa1111", "h3", f"my key is {secret}"),
    said("aaaa1111", "h4", "an old complaint", days=20),
    said("aaaa1111", "h5", "a message from a machine", kind="task-notification"),
    *call("aaaa1111", 1, "Bash", {"command": "python x.py"}, "Exit code 1\n/Users/a/x.py: command not found: python"),
    *call("aaaa1111", 2, "Bash", {"command": "python y.py"}, "Exit code 1\n/Users/b/y.py: command not found: python", side=True),
    *call("aaaa1111", 3, "Bash", {"command": "ls"}, "fine", error=False),
    *call("aaaa1111", 4, "Bash", {"command": "cat big"}, "x" * 30000, error=False),
    *call("aaaa1111", 6, "SubagentHandback", {"message": "FINDINGS\n\n1. a bug"}, "", error=False, side=True),
    *call("aaaa1111", 7, "Bash", {"command": "cd /x && X=1 cat big"}, "x" * 30000, error=False),
    *call("aaaa1111", 5, "Edit", {"file_path": "/a"}, "only once"),
]
lines(claude / "projects/-a/aaaa1111.jsonl", a)
# A fork starts with a copy of everything before it
lines(claude / "projects/-a/bbbb2222.jsonl", [{**e, "sessionId": "bbbb2222"} for e in a] + [said("bbbb2222", "h9", "the pipe hides the exit code again")])
pi = {"role": "toolResult", "toolCallId": "c1", "toolName": "bash", "isError": True, "content": [{"type": "text", "text": "/tmp/z.py: command not found: python"}]}
ask = {"role": "assistant", "content": [{"type": "toolCall", "id": "c1", "name": "bash", "arguments": {"command": "python z.py"}}]}
chain = {"role": "toolResult", "toolCallId": "c2", "toolName": "subagent", "isError": False, "content": [], "details": {"results": [{"agent": "reviewer", "messages": [
    {"role": "assistant", "content": [{"type": "toolCall", "id": "c9", "name": "bash", "arguments": {"command": "python q.py"}}]},
    {**pi, "toolCallId": "c9"},
    {"role": "assistant", "content": [{"type": "text", "text": "STUCK: no python here"}]},
]}]}}
big = [{"role": "assistant", "content": [{"type": "toolCall", "id": "c5", "name": "bash", "arguments": {"command": "cat big"}}]}, {**pi, "toolCallId": "c5", "isError": False, "content": [{"type": "text", "text": "x" * 30000}]}]
lines(home / ".pi/agent/sessions/--a--/x.jsonl", [{"type": "session", "id": "cccc3333", "timestamp": ago()}] + [{"type": "message", "id": f"m{i}", "timestamp": ago(), "message": m} for i, m in enumerate((ask, pi, chain, *big))])

answer, asked = home / "answer.json", home / "asked.txt"
write(home / "bin/claude", f'#!/bin/sh\nprintf "%s\\n" "$@" > {home}/args.txt\ncat > {asked}\ncat {answer}\n')
(home / "bin/claude").chmod(0o755)
write(home / "bin/osascript", f'#!/bin/sh\nprintf "%s\\n" "$@" >> {home}/told.txt\n')
(home / "bin/osascript").chmod(0o755)


def run(*args, **reply):
    answer.write_text(json.dumps({"is_error": False, "total_cost_usd": 1.25, "structured_output": {"changes": [], "tools": [], **reply}}))
    (home / "told.txt").write_text("")
    return subprocess.run([sys.executable, "-I", SCRIPT, *args], env=env, capture_output=True, text=True)


digest = json.loads(run("--digest").stdout)
fails = [i for i in digest["items"] if i["kind"] == "failed"]
check("one failure, seen by both tools and by their agents, is one item", len(fails) == 1 and fails[0]["times"] == 4 and fails[0]["sessions"] == 2, digest["items"])
check("what a fork copied counts once", [w["text"] for w in digest["words"]].count("stop using tail on a pipe") == 1, digest["words"])
check("only what the owner typed, in the last week", len(digest["words"]) == 4, digest["words"])
check("no keys", secret not in json.dumps(digest) and "my key is" in json.dumps(digest), digest["words"])
check("what an agent found or was stuck on", [r["text"] for r in digest["replies"]] == ["FINDINGS\n\n1. a bug", "STUCK: no python here"], digest["replies"])
check("a large output goes by its program", [(i["what"], i["times"]) for i in digest["items"] if i["kind"] == "large output"] == [("bash: cat big", 3)], digest["items"])

quotes = [{"session": s, "text": t} for s, t in (("aaaa1111", "stop using tail on a pipe"), ("aaaa1111", "the exit code is lost"), ("bbbb2222", "the pipe hides the exit code again"))]
edit = lambda old, new, file=f"{setup}/CLAUDE.md": [{"file": file, "old": old, "new": new}]
good = {"title": "drop the tail rule", "why": "it hides exit codes", "items": [], "quotes": quotes, "edits": edit("- Read a log with `tail`\n", "")}
item = fails[0]["id"]
also = {"title": "say which python", "why": "it fails", "items": [item], "quotes": [], "edits": edit("be patient with everyone", "use `python3`")}
bad = [
    {**good, "title": "made-up quote", "quotes": quotes[:2] + [{"session": "bbbb2222", "text": "I love pipes"}]},
    {**good, "title": "one session", "quotes": quotes[:2] + [quotes[0]]},
    {**also, "title": "unknown item", "items": ["f99"]},
    {**also, "title": "longer", "edits": edit("Be kind", "Be kind, and never forget to be kind")},
    {**also, "title": "not once", "edits": edit("- Twice\n", "")},
    {**also, "title": "the sandbox", "edits": edit("True", "No", "modules/features/pi/box.py")},
    {**also, "title": "way out", "edits": edit("True", "No", f"{setup}/agents/../../pi/box.py")},
    {**also, "title": "no edits", "edits": []},
]
for start in range(0, len(bad), 3):
    out = run(changes=bad[start : start + 3])
    check(f"dropped: {', '.join(b['title'] for b in bad[start:start + 3])}", out.returncode == 0 and git("branch", "--list", "weekly/*") == "", (out.stderr, git("log", "--all", "--oneline")))
check("and nobody is called for nothing", (home / "told.txt").read_text() == "", (home / "told.txt").read_text())

out = run(changes=[good, also], tools=[{"title": "a shim for python", "why": "x", "items": [item]}])
branch = git("branch", "--list", "weekly/*").strip("*+ ")
check("each change is a commit on a branch of its own", git("log", "--format=%s", f"work..{branch}").split("\n") == ["say which python", "drop the tail rule"], (out.stderr, git("log", "--all", "--oneline")))
check("on top of the version in use", git("show", f"{branch}:{setup}/CLAUDE.md") == "# Rules\n\n- Be kind and use `python3`\n- Twice\n- Twice", git("show", f"{branch}:{setup}/CLAUDE.md"))
check("the repo is public, so no quote is in it", "pipe" not in git("log", "-p", "--format=%B", f"work..{branch}").replace("tail", ""), git("log", "-p", f"work..{branch}"))
check("the checkout is as it was", git("branch", "--show-current") == "main" and git("status", "--porcelain") == "" and len(git("worktree", "list").split("\n")) == 1, git("worktree", "list"))
report = next((home / ".local/state/weekly-review").glob("*.md")).read_text()
check("the report has the quotes, the counts and what a tool should do", all(t in report for t in ("stop using tail on a pipe", "a shim for python", "4 times", branch, "on top of `work`", "$1.25")) and "week before" not in report, report)
check("and the owner is told", branch in (home / "told.txt").read_text(), (home / "told.txt").read_text())
args = (home / "args.txt").read_text().split("\n")
check("the model gets no tools and leaves no session", args[args.index("--tools") + 1] == "" and "--safe-mode" in args and "--no-session-persistence" in args, args)
check("it reads the setup in use", "- Read a log with `tail`" in asked.read_text() and "Old rule" not in asked.read_text(), asked.read_text()[:800])

state = home / ".local/state/weekly-review"
(state / "2020-01-01.json").write_text(json.dumps({"items": [{"what": fails[0]["what"], "times": 9}]}))
before = git("rev-parse", branch)
out = run(changes=[good])
check("a second run on that day leaves the branch alone", out.returncode != 0 and git("rev-parse", branch) == before, out.stderr)
git("branch", "-D", branch)
run()
check("the next report has the numbers of the week before", "4 times (9 the week before)" in next(state.glob("*.md")).read_text(), next(state.glob("*.md")).read_text())
answer_text = '{"is_error": true, "result": "limit reached"}'
write(home / "bin/claude", f"#!/bin/sh\ncat > /dev/null\necho '{answer_text}'\nexit 1\n")
out = run()
check("a failure is told, and leaves nothing behind", out.returncode != 0 and "limit reached" in out.stderr and (home / "told.txt").read_text() and not git("branch", "--list", "weekly/*") and len(git("worktree", "list").split("\n")) == 1, (out.stderr, git("branch", "-a")))
print("all passed" if not failed else f"{failed} failed")
sys.exit(bool(failed))
