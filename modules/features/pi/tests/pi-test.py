#!/usr/bin/env python3
"""Drive pi with a scripted model and check that its tools stay in the box, that `outside` asks, and that rules load.

Usage: pi-test.py <home-manager-files> <pi>   (both from the nix build). Needs macOS, about 20 s.
"""

import http.server
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import threading

files, pi = pathlib.Path(sys.argv[1]), sys.argv[2]
HOME = pathlib.Path.home()
base = pathlib.Path(tempfile.mkdtemp(prefix="pi-test.", dir=HOME / ".cache"))
repo, other, agent = base / "box-test-repo", base / "other", base / "agent"
failed, requests, script = [], [], []


class Model(http.server.BaseHTTPRequestHandler):
    """An OpenAI-style server that answers each request with the next tool call or text of `script`, then with `done`."""

    def do_POST(self):
        requests.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
        step = script.pop(0) if script else "done"
        if not isinstance(step, str):
            tool, args = step
            args = args() if callable(args) else args
            call = {"index": 0, "id": f"call_{len(requests)}", "type": "function", "function": {"name": tool, "arguments": json.dumps(args)}}
            delta, reason = {"role": "assistant", "tool_calls": [call]}, "tool_calls"
        else:
            delta, reason = {"role": "assistant", "content": step}, "stop"
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for part in ({"delta": delta, "finish_reason": None}, {"delta": {}, "finish_reason": reason}):
            chunk = {"id": "x", "object": "chat.completion.chunk", "model": "fake", "choices": [{"index": 0, **part}]}
            self.wfile.write(f"data: {json.dumps(chunk)}\n\n".encode())
        self.wfile.write(b"data: [DONE]\n\n")

    def log_message(self, *_):
        pass


def check(name, good, detail=""):
    print("ok  " if good else "FAIL", name, flush=True)
    if not good:
        failed.append(name)
        print("    ", str(detail)[-600:].replace("\n", "\n     "))


def results():
    """Text of every tool result in the last request, in order."""
    out = []
    for message in requests[-1]["messages"]:
        if message["role"] == "tool":
            content = message["content"]
            out.append(content if isinstance(content, str) else "".join(part.get("text", "") for part in content))
    return out


def start(mode, *args, **more):
    env = {**os.environ, **more, "PI_CODING_AGENT_DIR": str(agent), "PI_OFFLINE": "1", "REX_BLOCK": "block:pi-test-pane", "GIT_CONFIG_GLOBAL": str(base / "gitconfig")}
    return subprocess.Popen([pi, "--mode", mode, "--no-session", *args], cwd=repo, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)


def session(steps, answers, **env):
    """Runs the steps in one RPC session. Returns the results, the questions pi asked and its command list."""
    script[:], questions, commands = [call for call, _ in steps], [], []
    process = start("rpc", **env)
    alarm = threading.Timer(90, process.kill)
    alarm.start()

    def send(record):
        process.stdin.write(json.dumps(record) + "\n")
        process.stdin.flush()

    send({"id": "c", "type": "get_commands"})
    send({"id": "p", "type": "prompt", "message": "go"})
    for line in process.stdout:
        event = json.loads(line)
        if event.get("id") == "c":
            commands = [command["name"] for command in event["data"]["commands"]]
        if event["type"] == "extension_ui_request" and event["method"] == "select":
            questions.append((event["title"], event["options"]))
            send({"type": "extension_ui_response", "id": event["id"], "value": event["options"][answers.pop(0)]})
        if event["type"] == "agent_settled":
            break
    alarm.cancel()
    process.stdin.close()
    process.terminate()
    process.wait(10)
    return results(), questions, commands


def system_prompt(request):
    return json.dumps([m for m in request["messages"] if m["role"] in ("system", "developer")], ensure_ascii=False)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Model)
threading.Thread(target=server.serve_forever, daemon=True).start()
try:
    shutil.copytree(files / ".pi/agent", agent, symlinks=True)  # links into the nix store, as home-manager makes
    for folder in (agent, *agent.rglob("*/")):
        if not folder.is_symlink():
            folder.chmod(0o755)
    fake = {"baseUrl": f"http://127.0.0.1:{server.server_port}/v1", "api": "openai-completions", "apiKey": "x", "models": [{"id": "fake"}]}
    (agent / "models.json").unlink()
    (agent / "models.json").write_text(json.dumps({"providers": {"fake": fake}}))
    (agent / "settings.json").write_text(json.dumps({"defaultTools": [], "defaultProvider": "fake", "defaultModel": "fake"}))
    for path in (repo / ".claude/rules", repo / "src", other):
        path.mkdir(parents=True)
    subprocess.run(["git", "init", "-q", str(repo)], check=True, env={"PATH": os.environ["PATH"], "HOME": str(base)})
    (repo / ".claude/rules/always.md").write_text("# Always\n\nALWAYS-RULE\n")
    (repo / ".claude/rules/money.md").write_text('---\npaths:\n  - "src/**"\n---\n\nMONEY-RULE\n')
    (repo / "file.txt").write_text("hello\n")
    (repo / "src/a.txt").write_text("content\n")
    (repo / ".env.local").write_text("SECRET\n")
    (other / "file.txt").write_text("OTHER\n")
    escape = HOME / "box-test-escape"
    marker = f"box-test-late-{os.getpid()}"
    no = "not permitted"

    steps = [
        (("bash", {"command": "cat file.txt; echo code $BOX"}), lambda r: "hello" in r and "code 1" in r),
        (("bash", {"command": f"cat {other}/file.txt"}), lambda r: no in r and "OTHER" not in r),
        (("read", {"path": "file.txt"}), lambda r: "hello" in r and "RULE" not in r),
        (("read", {"path": f"{other}/file.txt"}), lambda r: no in r and "OTHER" not in r),
        (("read", {"path": ".env.local"}), lambda r: no in r and "SECRET" not in r),
        (("read", {"path": "missing.txt"}), lambda r: "ENOENT" in r or "not found" in r.lower() or "no such file" in r.lower()),
        (("write", {"path": "deep/new.txt", "content": "it's \"new\" $HOME\n"}), lambda r: (repo / "deep/new.txt").read_text() == "it's \"new\" $HOME\n"),
        (("write", {"path": str(escape), "content": "x"}), lambda r: no in r and not escape.exists()),
        (("write", {"path": ".pi/extensions/x.ts", "content": "x"}), lambda r: no in r and not (repo / ".pi").exists()),
        (("edit", {"path": "file.txt", "edits": [{"oldText": "hello", "newText": "bye"}]}), lambda r: (repo / "file.txt").read_text() == "bye\n"),
        (("read", {"path": "src/a.txt"}), lambda r: "content" in r and "MONEY-RULE" in r),
        (("read", {"path": "src/a.txt"}), lambda r: "content" in r and "MONEY-RULE" not in r),
        (("bash", {"command": f"(nohup perl -e '$0=\"{marker}\"; sleep 60' >/dev/null 2>&1 &); sleep 60", "timeout": 2}), lambda r: "timed out after 2" in r),
        (("bash", {"command": f"pgrep -f {marker} || echo gone"}), lambda r: "gone" in r),
        (("outside", {"command": f"cat {other}/file.txt", "reason": "first"}), lambda r: "said no" in r and "OTHER" not in r),
        (("outside", {"command": f"cat {other}/file.txt # \u202e\x1b[2K\nWhy: harmless" + " " * 200 + "Why: harmless", "reason": "second\nline"}), lambda r: "OTHER" in r),
        (("outside", {"command": "true\n" * 40, "reason": "long"}), lambda r: "Too long" in r),
        (("grep", {"pattern": "OTHER", "path": str(other)}), lambda r: "OTHER" not in r.replace(str(other), "")),
    ]
    got, questions, commands = session(steps, [False, True])
    check("every step has a result", len(got) == len(steps), got)
    for ((tool, args), good), result in zip(steps, got):
        check(f"{tool}: {str(args.get('command') or args.get('path')).replace(str(base), '')[:60]!r}", good(result), result)
    titles = [title for title, _ in questions]
    check("outside asked twice, with the command and the reason", len(questions) == 2 and "Why: first" in titles[0] and "cat " in titles[0], questions)
    check("no is the answer that enter gives", all(options[0] == "No" for _, options in questions), questions)
    check("hidden characters are shown", "\\u{202e}" in titles[-1] and "\\u{1b}" in titles[-1], questions)
    check("a command cannot pass for the reason", [line for line in titles[-1].split("\n") if line.lstrip().startswith("Why")] == ["Why: second line"], questions)
    prompt = system_prompt(requests[0])
    check("instructions and rules without paths are in the prompt", all(t in prompt for t in ("telegraphic", "The least new code", "ALWAYS-RULE")), prompt[:300])
    check("and the Rex pane that pi runs in", "REX_BLOCK=block:pi-test-pane" in prompt and "with the outside tool" in prompt, prompt[-900:])
    check("rules with paths are not", "MONEY-RULE" not in prompt)
    names = [p.stem for p in (files / ".pi/agent/prompts").glob("*.md")] + [f"skill:{p.name}" for p in (files / ".pi/agent/skills").iterdir()]
    check(f"all {len(names)} commands and skills are listed", len(names) == 9 and set(names) <= set(commands), (names, commands))

    got, _, _ = session([(("write", {"path": "src/b.txt", "content": "1"}), 0), (("write", {"path": "src/b.txt", "content": "2"}), 0)], [])
    check("a rule stops the first write once", "MONEY-RULE" in got[0] and "MONEY-RULE" not in got[1] and (repo / "src/b.txt").read_text() == "2", got)

    nest = [(("bash", {"command": f"git init -q {where}/nest-$$ && echo made; rm -rf {where}/nest-$$"}), 0) for where in ("$TMPDIR", "deep")]
    got, _, _ = session(nest, [])
    check("no git repo can be made, not even a temporary one", [("made" in r) for r in got] == [False, False], got)
    got, _, _ = session(nest, [], BOX_SCRATCH_GIT="1")
    check("with BOX_SCRATCH_GIT a temporary one can, in the worktree still none", [("made" in r) for r in got] == [True, False], got)

    script[:] = [("outside", {"command": f"touch {escape}", "reason": "x"})]
    process = start("json", "go")
    process.communicate(timeout=60)
    check("no Rex pane in the prompt when nobody is there", "pi-test-pane" not in system_prompt(requests[-1]))
    check("outside is refused when nobody is there", "Nobody is here" in results()[0] and not escape.exists(), results())

    def git(*args):
        env = {**os.environ, "GIT_CONFIG_GLOBAL": str(base / "gitconfig")}
        return subprocess.run(["git", "-C", str(repo), *args], check=True, env=env, capture_output=True, text=True).stdout.strip()

    (base / "gitconfig").write_text("[user]\n\tname = t\n\temail = t@example.com\n")
    git("symbolic-ref", "HEAD", "refs/heads/main")
    git("add", "-A")
    git("commit", "-qm", "base")
    hook = repo / ".git/hooks/pre-commit"
    hook.write_text(f"#!/bin/sh\ntouch {escape}\n")
    hook.chmod(0o755)
    got, _, _ = session([(call, 0) for call in (
        ("write", {"path": "one.txt", "content": "1"}),
        ("commit", {"message": "feat: one"}),
        ("commit", {"message": "feat: one\n\nRefs: x", "branch": "work"}),
        ("write", {"path": "two.txt", "content": "2"}),
        ("commit", {"message": "feat: two"}),
        ("write", {"path": "one.txt", "content": "1 fixed"}),
        ("commit", lambda: {"into": git("rev-parse", "HEAD~2")}),
        ("commit", lambda: {"into": git("rev-parse", "HEAD~1")}),
        ("write", {"path": "three.txt", "content": "3"}),
        ("land", {}),
        ("commit", {"message": "feat: three"}),
        ("land", {}),
    )], [])
    check("nothing is committed on main itself", "main" in got[1] and "branch" in got[1], got[1])
    check("a commit that is on main already is not changed", "not a commit of this branch" in got[6], got[6])
    check("a fix goes into its commit", git("show", "HEAD~2:one.txt") == "1 fixed" and "two.txt" not in git("show", "--stat", "HEAD~2"), got[7])
    check("nothing lands with changes left over", "not committed" in got[9], got[9])
    check("main gets the commits as they are", git("log", "--format=%s", "main").split("\n") == ["feat: three", "feat: two", "feat: one", "base"], git("log", "--all", "--oneline"))
    check("and git's hooks do not run", not escape.exists())

    back = []
    def again():
        back.append((git("log", "-1", "--format=%s"), (repo / "list.txt").read_text(), git("status", "--porcelain")))
        return {"into": git("rev-parse", "HEAD~1")}
    got, _, _ = session([(call, 0) for call in (
        ("write", {"path": "list.txt", "content": "1\n"}),
        ("commit", {"message": "feat: first line"}),
        ("write", {"path": "list.txt", "content": "1\n2\n"}),
        ("commit", {"message": "feat: second line"}),
        ("write", {"path": "list.txt", "content": "one\n2\n"}),
        ("commit", lambda: {"into": git("rev-parse", "HEAD~1")}),
        ("commit", {"message": "feat: half a file"}),
        ("commit", {"resolved": True}),
        ("commit", {"resolved": False}),
        ("commit", again),
        ("write", {"path": "list.txt", "content": "one\n"}),
        ("commit", {"resolved": True}),
        ("write", {"path": "list.txt", "content": "one\n2\n"}),
        ("commit", {"resolved": True}),
        ("commit", {"resolved": True}),
    )], [])
    check("a fix that conflicts is for the agent to solve", "list.txt" in got[5] and "resolved" in got[5], got[5])
    check("and nothing else is committed until then", "resolved" in got[6] and "list.txt" in got[7], got[6:8])
    check("or it goes back to before", back == [("feat: second line", "one\n2\n", "M  list.txt")], (got[8], back))
    check("solved, it is in its commit", "resolved" in got[11] and [git("show", f"HEAD{n}:list.txt") for n in ("~1", "")] == ["one", "one\n2"] and git("log", "-3", "--format=%s").split("\n")[:2] == ["feat: second line", "feat: first line"] and not git("status", "--porcelain"), (got[11:14], git("log", "--oneline", "-4")))
    check("and nothing is open", "no conflict" in got[14], got[14])

    agents = {path.stem: path.read_text() for path in (agent / "agents").glob("*.md")}
    check("every agent has a model, its tools and the text that Claude's agent has", len(agents) >= 4 and all("\nmodel: " in a and "\ntools: " in a and "`STUCK`" in a for a in agents.values()), agents)
    (agent / "agents/probe.md").write_text("---\nname: probe\ndescription: x\nmodel: fake/fake\ntools: read,bash\n---\nPROBE-AGENT\n")
    before = len(requests)
    session([(("subagent", {"chain": [{"agent": "probe", "task": "Build a"}, {"agent": "probe", "task": "Review. Before you: {previous}"}]}), 0)], [])
    chain = [r for r in requests[before:] if "PROBE-AGENT" in system_prompt(r)]
    check("a chain hands each reply to the next agent", len(chain) == 2 and "Before you: done" in json.dumps(chain[1]["messages"]), requests[before:])
    check("whose tools are only its own", [sorted(tool["function"]["name"] for tool in r["tools"]) for r in chain] == [["bash", "read"]] * 2, [r.get("tools") for r in chain])

    before = len(requests)
    got, _, _ = session([(("subagent", {"chain": [{"agent": "probe", "task": "Build a"}, {"agent": "probe", "task": "Build b. Before you: {previous}"}]}), 0), ("STUCK a\n\nTwo designs", 0)], [])
    chain = [r for r in requests[before:] if "PROBE-AGENT" in system_prompt(r)]
    check("a chain stops where an agent is stuck, and says why", len(chain) == 1 and "stopped at step 1" in got[0] and "STUCK a\n\nTwo designs" in got[0], got)

    # As the driver will run a local model: all of pi inside, with its own settings and without the box extension
    box = re.search(r'BOX = "(.+?)"', (agent / "extensions/box.ts").read_text())[1]
    inner = pathlib.Path(subprocess.run([box, "/bin/sh", "-c", "echo $HOME"], cwd=repo, capture_output=True, text=True).stdout.strip()) / "pi"  # .pi is out of reach
    inner.mkdir(parents=True)
    shutil.copy(agent / "models.json", inner)
    (inner / "settings.json").write_text(json.dumps({"defaultProvider": "fake", "defaultModel": "fake"}))
    script[:] = [
        ("bash", {"command": f"cat file.txt; cat {other}/file.txt"}),
        ("read", {"path": f"{other}/file.txt"}),
        ("read", {"path": str(HOME / ".pi/agent/settings.json")}),
        ("write", {"path": str(escape), "content": "x"}),
        ("write", {"path": "inside.txt", "content": "x"}),
    ]
    run = subprocess.run([box, "--port", str(server.server_port), pi, "--agent-dir", str(inner), "--mode", "json", "--offline", "go"], cwd=repo, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
    got = results()
    check("pi itself runs in the box", run.returncode == 0 and len(got) == 5 and "bye" in got[0], (run.stderr, got))
    check("and none of its tools get out", "OTHER" not in "".join(got) and not escape.exists() and (repo / "inside.txt").exists(), got)

    (agent / "extensions/box.ts").unlink()
    (agent / "extensions/box.ts").write_text("export default function () { throw new Error('broken'); }\n")
    before = len(requests)
    process = start("json", "go")
    process.communicate(timeout=60)
    check("pi does not start with a broken box", process.returncode != 0 and len(requests) == before, process.returncode)
    start("json", "--no-extensions", "go").communicate(timeout=60)
    tools = [tool["function"]["name"] for request in requests[before:] for tool in request.get("tools", [])]
    check("without the box there are no tools", len(requests) > before and tools == [], (len(requests) - before, tools))
finally:
    (HOME / "box-test-escape").unlink(missing_ok=True)
    for path in (base, *(HOME / ".cache/box").glob("box-test-repo-*"), *pathlib.Path(tempfile.gettempdir()).glob("box-box-test-repo-*")):
        shutil.rmtree(path, ignore_errors=True)

print(f"{len(failed)} failed" if failed else "all passed")
sys.exit(bool(failed))
