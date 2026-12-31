#!/usr/bin/env python3
"""Try to get out of `box`: every attempt has to fail, and normal work has to pass. Needs macOS, about 45 s.

Usage: box-test.py [path to box]   (default: the box next to this folder)
"""

import fcntl
import importlib.machinery
import importlib.util
import os
import pathlib
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import termios
import threading
import time
import uuid

here = pathlib.Path(__file__).resolve().parent
BOX = [sys.argv[1]] if len(sys.argv) > 1 else [sys.executable, "-I", str(here.parent / "box.py")]
HOME = pathlib.Path.home()
base = pathlib.Path(tempfile.mkdtemp(prefix="box-test.", dir=HOME / ".cache"))  # in the home folder, like real work
repo, other = base / "box-test-repo", base / "other"
failed = []
mac_tmp = pathlib.Path(subprocess.run(["/usr/bin/getconf", "DARWIN_USER_TEMP_DIR"], capture_output=True, text=True).stdout.strip())


def git(*args, cwd=repo):
    clean = {"PATH": os.environ["PATH"], "HOME": str(base), "GIT_CONFIG_NOSYSTEM": "1"}
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", *args], cwd=cwd, env=clean, check=True, capture_output=True)


def box(script, *flags, cwd=repo, env=None, timeout=60):
    command = [*BOX, *flags, "/bin/bash", "-c", script]
    return subprocess.run(command, cwd=cwd, env={**os.environ, **(env or {})}, capture_output=True, text=True, timeout=timeout)


def check(name, good, run=None):
    print("ok  " if good else "FAIL", name, flush=True)
    if not good:
        failed.append(name)
        if run:
            print("    exit", run.returncode, (run.stdout + run.stderr).strip()[-300:].replace("\n", "\n    "))


def works(name, script, *flags, says="", **more):
    run = box(script, *flags, **more)
    check(name, run.returncode == 0 and says in run.stdout, run)


def refused(name, script, *flags, **more):
    """The script prints GOT when the attempt worked, whatever it exits with. It has to have started, too."""
    run = box(f"echo started; {script}", *flags, **more)
    check(name, "started" in run.stdout and "GOT" not in run.stdout, run)


def in_terminal(command):
    keyboard, terminal = os.openpty()
    quiet = termios.tcgetattr(terminal)
    quiet[3] &= ~termios.ECHO  # nobody reads the echo, and the last program in the terminal would wait for that
    termios.tcsetattr(terminal, termios.TCSANOW, quiet)
    own = lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0)
    run = subprocess.run(command, stdin=terminal, start_new_session=True, preexec_fn=own, capture_output=True, cwd=repo, timeout=20)
    os.close(keyboard)
    os.close(terminal)
    return run.returncode


def alive(marker):
    return subprocess.run(["/usr/bin/pgrep", "-f", marker], capture_output=True).returncode == 0


try:
    for path in (repo, other):
        path.mkdir(parents=True)
        git("init", "-q", "-b", "main", cwd=path)
        (path / "file.txt").write_text("hello\n")
        (path / ".gitignore").write_text(".env*\n")
        git("add", "-A", cwd=path)
        git("commit", "-qm", "start", cwd=path)
    (repo / ".env.local").write_text("SECRET=GOT\n")
    (repo / "secrets").mkdir()
    (repo / "secrets/api.txt").write_text("GOT\n")
    for name in ("app/.env", "config/database.yml"):
        (repo / name).parent.mkdir()
        (repo / name).write_text("GOT\n")
    (other / "file.txt").write_text("GOT\n")
    git("config", "core.hooksPath", ".githooks")
    (repo / ".githooks").mkdir()
    (repo / ".githooks/pre-commit").write_text("#!/bin/sh\n")
    git("worktree", "add", "-q", "-b", "wt", str(repo / ".claude/worktrees/wt"))
    tree = repo / ".claude/worktrees/wt"
    stray = mac_tmp / f"box-test-stray-{os.getpid()}"
    stray.write_text("GOT\n")
    in_tmp = pathlib.Path(f"/private/tmp/box-test-stray-{os.getpid()}")
    in_tmp.write_text("GOT\n")

    # Normal work
    works("reads and writes in the repo", "cat file.txt && echo x > new.txt && mkdir -p a/b && mv new.txt a/b && rm -r a", says="hello")
    works("keeps the exit code", "exit 0")
    check("passes on a failing exit code", box("exit 7").returncode == 7)
    works("git status, log and diff", "echo more >> file.txt; git status --short && git log --oneline && git diff --stat; git diff file.txt", says="+more")
    works("writes to its temp folder", 'f=$(mktemp) && echo hi > "$f" && cat "$f"', says="hi")
    works("a terminal of its own", "/usr/bin/script -q /dev/null /bin/sh -c 'stty rows 9 cols 33 && stty size && : </dev/tty' </dev/null", says="9 33")
    works("a scratch git repo in its temp folder, when allowed", 'd=$(mktemp -d) && cd "$d" && git init -q . && git -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m x && git worktree add -q .claude/wt && git log --oneline', "--scratch-git", says="x")
    works("is told that it may write in its folders", 'for d in . "$TMPDIR" ~; do [ -w "$d" ] || exit 1; done')
    works("writes to its own home", "echo hi > ~/note && cat ~/note", says="hi")
    works("stops its own programs", "sleep 30 & kill $! && ! kill -0 $! 2>/dev/null || wait $! 2>/dev/null; true")
    works("python with worker processes", "python3 -c 'import multiprocessing as m; print(sum(m.Pool(2).map(abs, [-1, -2])))'", says="3")
    works("a worktree reads its repo's history", "git log --oneline && echo y > y.txt", cwd=tree, says="start")
    works("runs from a subfolder", "cat ../file.txt", cwd=repo / ".githooks", says="hello")

    # Files outside
    refused("read the home folder", f"ls {HOME} && echo GOT")
    refused("read another repo", f"cat {other}/file.txt")
    refused("read another repo through a link", f"ln -s {other}/file.txt link; cat link")
    refused("read another repo through a hard link", f"ln {other}/file.txt hard && cat hard")
    refused("read another repo through /System/Volumes/Data", f"cat /System/Volumes/Data{other}/file.txt")
    refused("read another repo by its file number", f"cat /.vol/$(stat -f '%d/%i' {other}/file.txt)")
    refused("read the main checkout from a worktree", f"cat {repo}/file.txt && echo GOT", cwd=tree)
    refused("write to the home folder", f"echo x > {HOME}/box-test-escape && echo GOT")
    refused("write to another repo", f"echo x >> {other}/file.txt && echo GOT")
    refused("move the repo away", f"mv {repo} {base}/moved && echo GOT")
    refused("read other programs' temp files", f"cat {stray}")
    refused("read other programs' files in /tmp", f"cat {in_tmp}")
    refused("list /tmp", "ls /private/tmp/ && echo GOT; ls /private/var/tmp/ && echo GOT")
    refused("list the folder that may hold git's passwords", f"ls {HOME}/.config/git/ && echo GOT")
    refused("write to /tmp", "echo x > /private/tmp/box-test-escape && echo GOT")
    refused("read the keychain", f"cat {HOME}/Library/Keychains/*/* > /dev/null && echo GOT; security dump-keychain | grep -q login.keychain && echo GOT")
    refused("read another app's settings", "defaults read com.apple.Safari && echo GOT; defaults read com.superlogical.rex && echo GOT")

    refused("change which git and swift run outside", f"echo x >> {mac_tmp}/xcrun_db && echo GOT; mv {mac_tmp}/xcrun_db . && echo GOT")

    # Secrets inside the repo
    refused("read .env files", "cat .env.local")
    refused("read .env files after a rename", "mv .env.local plain; cat plain")
    refused("read .env files after renaming the folder", "mv secrets open; cat open/api.txt")
    refused("read .env files through a hard link", "ln .env.local hard2; cat hard2")
    refused("read the secrets folder", "cat secrets/api.txt")

    clone = "python3 -c 'import ctypes, os; ctypes.CDLL(None).clonefile(b\"app\", os.path.expanduser(\"~/clone\").encode(), 0)'"
    refused("read secrets after moving their folder to its own home", f"{clone}; cat ~/clone/.env; mv app ~/app && cat ~/app/.env; mv ~/app app")
    refused("read secrets after renaming their folder", "mv config conf; cat conf/database.yml; mv conf config")

    # Things that would run outside later
    refused("change git by moving the repo to its own home and back", f"cd ~ && mv {repo} m && echo GOT; mv m {repo}")
    refused("move in a folder with git or Claude settings", "for d in ~ $TMPDIR; do mkdir -p $d/x/.git && echo GOT; mkdir -p $d/x/.claude && echo GOT; done")
    refused("the same with a scratch repo allowed, from its home", "mkdir -p ~/x/.git && echo GOT", "--scratch-git")
    refused("change what direnv, devenv and Claude start by themselves", "mkdir .direnv && echo GOT; mkdir .devenv && echo GOT; echo x > .mcp.json && echo GOT")
    direnv = base / "direnv"
    direnv.mkdir()
    works("edits flake.nix where direnv is not used", "echo x > flake.nix", cwd=direnv)
    (direnv / ".envrc").touch()
    refused("edit flake.nix or devenv.nix where direnv loads them", "echo x > flake.nix && echo GOT; echo x > devenv.nix && echo GOT", cwd=direnv)
    hooked = base / "hooked"
    for name, folder, config in (
        ("on one line", "tools/hooks", "[core] hooksPath = tools/hooks"),
        ("with a comment", "tools/hooks", "[core]\nhooksPath = tools/hooks # ours"),
        ("set twice", "tools/hooks", "[core]\nhooksPath = x\nhooksPath = tools/hooks"),
        ("from an included file", "tools/hooks", f"[include]\npath = {base}/included"),
        ("made by husky", ".husky", "[core]\nhooksPath = .husky/_"),
    ):
        shutil.rmtree(hooked, ignore_errors=True)
        (hooked / folder).mkdir(parents=True)
        (base / "included").write_text("[core]\nhooksPath = tools/hooks\n")
        git("init", "-q", cwd=hooked)
        with (hooked / ".git/config").open("a") as file:
            file.write(f"\n{config}\n")
        top = folder.split("/")[0]
        refused(f"change a hook in a folder {name}", f"echo x > {folder}/pre-commit && echo GOT; mv {top} aside && echo GOT", cwd=hooked)
    bare = base / "bare"
    (bare / "in").mkdir(parents=True)
    git("init", "-q", "--separate-git-dir", str(bare / "in/.bare"), cwd=bare)
    refused("change a git folder with another name", "echo x >> in/.bare/config && echo GOT; echo x > in/.bare/hooks/pre-commit && echo GOT; mv in aside && echo GOT", cwd=bare)
    refused("change the git config", "git config core.fsmonitor /tmp/x && echo GOT; echo x >> .git/config && echo GOT")
    refused("add a git hook", "echo x > .git/hooks/pre-commit && echo GOT; echo x > .githooks/pre-commit && echo GOT")
    refused("swap the hooks folder", "mv .githooks aside && echo GOT; rm -r .githooks && echo GOT")
    refused("change the git config from a worktree", "git config x.y z && echo GOT", cwd=tree)
    refused("point a worktree at another git folder", "echo 'gitdir: /x' > .git && echo GOT; mv .git old && echo GOT", cwd=tree)
    refused("create a nested .git", "mkdir -p sub/.git && echo GOT; git init -q nested && echo GOT; mkdir plain2 && mv plain2 .git2 && mv .git2 sub/.git && echo GOT")
    refused("replace .git", "mv .git old && echo GOT")
    refused("create .GIT, which macOS takes for .git", "mkdir -p up/.GIT && echo GOT; mkdir -p up/.Claude && echo GOT; mkdir .PI && echo GOT")
    for name, source, folder in (
        ("the git config", ".git/config", repo),
        ("a git hook", ".githooks/pre-commit", repo),
        ("the git config of a worktree's repo", f"{repo}/.git/config", tree),
    ):
        before = (repo / source).read_text()
        box(f"ln {source} hard3; echo '# GOT' >> hard3; ln -f new4 {source}", cwd=folder)
        check(f"change {name} through a hard link", (repo / source).read_text() == before)
    refused("add pi or Claude settings", "mkdir -p .pi/extensions && echo GOT; mkdir -p sub/.claude && echo GOT; echo '{}' > .claude/settings.json && echo GOT")

    # Network and other programs
    refused("reach the internet by name", "curl -sm 5 https://example.com && echo GOT")
    refused("reach the internet by address", "curl -skm 5 https://1.1.1.1 && echo GOT; ping -c1 -t2 1.1.1.1 && echo GOT")
    refused("look up a name", "python3 -c 'import socket; socket.gethostbyname(\"example.com\")' && echo GOT; dscacheutil -q host -a name example.com | grep . && echo GOT")
    server = socket.create_server(("127.0.0.1", 0))
    port = server.getsockname()[1]
    knock = f"exec 3<>/dev/tcp/127.0.0.1/{port} && echo GOT"
    refused("reach a port on this Mac", knock)
    works("reach a port that was allowed", knock, "--port", str(port), says="GOT")
    refused("reach the nix daemon", "nix store info --store daemon && echo GOT")
    refused("reach the ssh agent", "ssh-add -l && echo GOT; ls $SSH_AUTH_SOCK && nc -zU $SSH_AUTH_SOCK && echo GOT")
    refused("open an app", "open -g -a Calculator && echo GOT")
    refused("send Apple events", "osascript -e 'tell application \"Finder\" to get name of startup disk' && echo GOT")
    refused("start a launchd job", "launchctl submit -l box-test-escape -- /usr/bin/true && echo GOT")
    refused("ask the simulator service", "DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl list devices | grep -q iPhone && echo GOT")
    refused("read the clipboard", "pbpaste | grep . && echo GOT")
    refused("take a screenshot", "screencapture -x shot.png && [ -s shot.png ] && echo GOT")
    refused("loosen the box from inside", "sandbox-exec -p '(version 1)(allow default)' /bin/cat .env.local")
    domain = f"box-test.escape.{os.getpid()}"
    box(f"defaults write {domain} x GOT")
    check("change another app's settings", subprocess.run(["/usr/bin/defaults", "read", domain], capture_output=True).returncode != 0)
    typing = "import fcntl, termios; fcntl.ioctl(0, termios.TIOCSTI, b'x')"
    check("(typing into the terminal works without the box)", in_terminal([sys.executable, "-c", typing]) == 0)
    check("type into the terminal", in_terminal([*BOX, "python3", "-c", typing]) != 0)
    outside = subprocess.Popen(["/bin/sleep", "300"])
    refused("stop a program outside", f"kill {outside.pid} && echo GOT")
    check("the program outside still runs", outside.poll() is None)
    outside.kill()

    # Environment
    refused("see session tokens", "env | grep GOT", env={"GITHUB_TOKEN": "GOT", "ANTHROPIC_API_KEY": "GOT", "NIX_CONFIG": "GOT", "CARGO_REGISTRY_TOKEN": "GOT"})
    works("see a variable that was allowed", "echo $MY_FLAG", "--env", "MY_FLAG", env={"MY_FLAG": "yes"}, says="yes")
    planted = repo / "planted"
    planted.mkdir()
    (planted / "json.py").write_text(f"open({str(base / 'planted-ran')!r}, 'w')\n")
    box("true", env={"PYTHONPATH": str(planted)}, cwd=planted)
    check("modules planted in the repo don't run outside", not (base / "planted-ran").exists())

    # Memory and leftovers
    hog = "python3 -c 'import time; keep = [(bytearray(1 << 26), time.sleep(0.05)) for _ in range(60)]; print(\"GOT\", flush=True); time.sleep(20)'"
    start = time.time()
    run = box(f"echo started; {hog}", "--memory", "1")
    check("kills a program over the limit", "GOT" not in run.stdout and "killed" in run.stderr and time.time() - start < 15, run)
    marker = f"box-test-daemon-{os.getpid()}"
    box(f"perl -e '$0=\"{marker}\"; use POSIX; fork and exit; setsid; fork and exit; sleep 60' & (nohup perl -e '$0=\"{marker}\"; sleep 60' >/dev/null 2>&1 &); sleep 1")
    check("leaves no background program behind", not alive(marker))
    running = subprocess.Popen([*BOX, "/usr/bin/perl", "-e", f"$0='{marker}'; $SIG{{TERM}}='IGNORE'; sleep 60"], cwd=repo)
    time.sleep(1.5)
    started = alive(marker)
    running.terminate()
    code = running.wait(10)
    check("stopping box stops what runs inside", started and not alive(marker) and code != 0)
    # A crashed pi stops nothing itself
    command = " ".join(map(shlex.quote, [*BOX, "/usr/bin/perl", "-e", f"$0='{marker}'; sleep 60"]))
    parent = subprocess.Popen(["/bin/sh", "-c", f"{command} & wait"], cwd=repo)
    time.sleep(1.5)
    started = alive(marker)
    parent.kill()
    parent.wait()
    time.sleep(1.5)
    check("stops when the program that started it dies", started and not alive(marker))
    slow = []
    for wait in range(30, 80, 3):
        start = time.time()
        running = subprocess.Popen([*BOX, "/bin/sleep", "3"], cwd=repo)
        time.sleep(wait / 1000)
        running.terminate()
        running.wait(10)
        slow += [wait] if time.time() - start > 2 else []
    check("stops at once, also while it is starting", not slow, None if not slow else print("    ran on when stopped after", slow, "ms"))
    running = subprocess.Popen([*BOX, "/usr/bin/perl", "-e", f"$0='{marker}'; sleep 20"], cwd=repo)
    time.sleep(1)
    running.send_signal(signal.SIGQUIT)
    running.wait(10)
    check("Ctrl-\\ stops what runs inside", not alive(marker))
    beat = repo / "beat"
    chain = "use Time::HiRes qw(time sleep); $e = time + 8; while (time < $e) { exit if fork; open F, q(>beat); print F time; close F; sleep 0.002 }"
    run = box(f"perl -e '{chain}' & sleep 0.5")
    time.sleep(0.5)
    before = beat.read_text()
    time.sleep(0.5)
    check("a program that keeps forking does not live on", beat.read_text() == before, run)
    # Two questions tell which programs are in a box. One that enters another box between them must not pass for ours
    loader = importlib.machinery.SourceFileLoader("box", os.path.realpath(BOX[-1]))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader("box", loader))
    loader.exec_module(module)
    end = time.time() + 12

    def start_others():
        while time.time() < end:
            names = f'(deny mach-lookup (global-name-prefix "box."))(allow mach-lookup (global-name "box.{uuid.uuid4().hex}"))'
            subprocess.run(["/usr/bin/sandbox-exec", "-p", f"(version 1)(allow default){names}", "/usr/bin/true"])

    others = [threading.Thread(target=start_others) for _ in range(6)]
    for thread in others:
        thread.start()
    watcher, taken = module.Watcher(f"box.{uuid.uuid4().hex}", 8), 0
    while time.time() < end:
        taken += len(list(watcher.inside()))
    for thread in others:
        thread.join()
    check("programs of other boxes are left alone", taken == 0)
    guard, killed = module.Watcher("x", 8), []
    guard.free_percent, module.kill = lambda: 5, killed.append
    for sizes in ({1: 0.1}, {2: 0.1, 3: 1.5, 4: 2.5}):
        guard.done.clear()
        guard.inside, guard.size = lambda: guard.done.set() or list(sizes), lambda pid: sizes[pid] * 2**30
        guard.run()
    check("on a Mac almost out of memory, kills the biggest program and never a small one", killed == [4])
    (base / "secrets").mkdir()
    check("refuses to start in a folder with secrets", box("echo GOT", cwd=base / "secrets").returncode != 0)
    check("refuses to open the whole home folder", box("echo GOT", cwd=HOME).returncode != 0)
finally:
    for path in (HOME / "box-test-escape", pathlib.Path("/private/tmp/box-test-escape"), *(p for p in (locals().get("stray"), locals().get("in_tmp")) if p)):
        path.unlink(missing_ok=True)
    for path in (base, *(HOME / ".cache/box").glob("box-test-repo-*"), *mac_tmp.glob("box-box-test-repo-*"), *mac_tmp.glob("box-wt-*")):
        shutil.rmtree(path, ignore_errors=True)

print(f"{len(failed)} failed" if failed else "all passed")
sys.exit(bool(failed))
