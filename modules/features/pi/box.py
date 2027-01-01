#!/usr/bin/env -S python3 -I
"""Run a command that can only touch the repo it starts in.

Usage: box [--port N]... [--env NAME]... [--memory GB] [--scratch-git] command [argument]...

Inside: the worktree is writable, except git, hooks and what direnv and agents load by themselves. The rest of the home folder, secrets, the
internet, this Mac's ports, other programs and their files are out of reach. Each repo has its own home folder for caches
in ~/.cache/box and its own temp folder; both can be deleted at any time. Anything still running at the end is killed.
"""

import argparse
import ctypes
import hashlib
import os
import pathlib
import re
import signal
import subprocess
import sys
import threading
import time
import uuid

HOME = pathlib.Path(os.path.realpath(pathlib.Path.home()))
MAC_TMP, MAC_CACHE = (pathlib.Path(os.path.realpath(os.confstr(name))) for name in (65537, 65538))  # _CS_DARWIN_USER_*_DIR
GIT = "@git@" if os.path.exists("@git@") else "/usr/bin/git"  # not from PATH, which the repo can be on
WRAPPERS = str(pathlib.Path(__file__).resolve().parent / "box-bin")

# The same files as claude.nix keeps Claude from reading. One name each, because a folder above can be renamed.
SECRETS = r"/(\.env[^/]*|env\.php[^/]*|[^/]*\.(pem|key)|secrets|credentials|\.aws|\.ssh|docker-compose[^/]*\.yml|database\.yml)(/|$)"
# Programs outside run what is in these: pi, Claude Code, direnv, git
RUNS_OUTSIDE = r"/(.*/)?\.(git|pi|claude|direnv|devenv|mcp\.json)(/|$)"
# direnv loads these again at the next prompt, before anyone read the change
DIRENV = ("flake.nix", "flake.lock", "devenv.nix", "devenv.local.nix", "devenv.yaml", "devenv.lock", "shell.nix", "default.nix")

# What a shell, compilers and tests need. Tokens stay out because only these names go in.
ENV = re.compile(
    r"PATH|USER|LOGNAME|SHELL|TERM|COLORTERM|NO_COLOR|TZ|LANG|LC_\w+|CI"
    r"|SDKROOT|DEVELOPER_DIR|MACOSX_DEPLOYMENT_TARGET|CC|CXX|LD|AR|AS|NM|RANLIB|STRIP|(C|CXX|LD)FLAGS|(C|LIBRARY)_?PATH"
    r"|PKG_CONFIG_PATH|LIBCLANG_PATH|RUSTFLAGS|RUST_\w+|CARGO_(BUILD|TARGET|PROFILE)_\w+|NIX_(CC|BINTOOLS|CFLAGS|LDFLAGS)\w*"
)

PROFILE = """(version 1)
(deny default)
(import "dyld-support.sb")
(allow process-exec process-fork)
(allow signal process-info* (target same-sandbox))
(allow sysctl-read system-info iokit-get-properties)
(allow ipc-posix-sem)
(allow pseudo-tty)
(allow file-read* file-write* file-ioctl (literal "/dev/ptmx"))
; Only terminals opened inside have the extension
(allow file-read* file-write* file-ioctl (require-all (regex #"^/dev/ttys[0-9]+") (extension "com.apple.sandbox.pty")))

; Metal, for tests that draw
(allow iokit-open (iokit-user-client-class "AGXDeviceUserClient") (iokit-user-client-class "IOSurfaceSendRight")
  (iokit-registry-entry-class "IOSurfaceRootUserClient") (iokit-registry-entry-class "RootDomainUserClient"))
(allow mach-lookup (xpc-service-name "com.apple.MTLCompilerService") (global-name "com.apple.bsd.dirhelper")
  (global-name "com.apple.system.opendirectoryd.libinfo") (global-name "com.apple.system.opendirectoryd.membership")
  (global-name "com.apple.system.notification_center") (global-name "com.apple.system.logger")
  (global-name "com.apple.logd") (global-name "com.apple.fonts")
  (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon"))
(allow user-preference-read (preference-domain "kCFPreferencesAnyApplication"))
(allow ipc-posix-shm-read-data (ipc-posix-name "apple.shm.notification_center") (ipc-posix-name-regex #"^apple\\.cfprefs\\."))

; The last rule that matches wins
(allow file-read*)
(deny file-read* (subpath "/Users") (subpath "/Volumes") (subpath "/private/tmp") (subpath "/private/var/tmp")
  (subpath "/private/var/folders"))
(allow file-read-metadata)
(allow file-read* {read})
(allow file-write* {write})
(allow file-write-data file-ioctl (literal "/dev/null") (literal "/dev/zero") (literal "/dev/dtracehelper"))
(deny file-read-data file-write* {secrets})
(deny file-write* {protected})
; Not every write, or a program that asks whether it may write in the folder is told no
(deny file-write-unlink file-write-create {ways})
{ports}
; Only this run knows this name, which is how box finds its programs
(allow mach-lookup (global-name "{marker}"))
"""


def find_repo(start):
    """The worktree around `start` and its git folder. Reads the files itself: `git` on PATH could come from the repo."""
    for top in (start, *start.parents):
        dot = top / ".git"
        if dot.is_dir():
            return top, dot
        if dot.is_file():
            own = (top / dot.read_text().removeprefix("gitdir:").strip()).resolve()
            common = own / "commondir"
            return top, (own / common.read_text().strip()).resolve() if common.is_file() else own
    return start, None


def find_hooks(work):
    """Where git takes hooks from. Asks git: the setting has many spellings and can come from several files."""
    env = {"PATH": "/usr/bin:/bin", "HOME": str(HOME)}
    command = [GIT, "-C", str(work), "rev-parse", "--path-format=absolute", "--git-path", "hooks"]
    run = subprocess.run(command, env=env, capture_output=True, text=True)
    if run.returncode != 0:
        sys.exit(f"box: git cannot say where this repo's hooks are: {run.stderr.strip()}")
    hooks = pathlib.Path(os.path.normpath(run.stdout.rstrip("\n")))
    return hooks.parent if hooks.name == "_" else hooks  # husky's hooks in _ run the files next to it


def quote(text):
    if re.search(r'["\\\x00-\x1f]', str(text)):
        sys.exit(f"box: cannot protect a path with quotes, backslashes or control characters: {text!r}")
    return f'"{text}"'


def build_profile(work, git, home, tmp, cache, ports, marker, scratch_git):
    def under(*paths):
        return " ".join(f"(subpath {quote(p)})" for p in paths)

    def named(pattern, *folders):
        """Matches in every folder given: what is out of reach in one could be moved there from another."""
        for folder in folders:
            quote(folder)
        return " ".join(f'(regex #"^{re.sub(r"([.^$*+?()\[\]{}|])", r"\\\1", str(folder))}{pattern}")' for folder in folders)

    writable = (work, home, tmp, cache)
    fixed = [git, *{hooks := find_hooks(work), pathlib.Path(os.path.realpath(hooks))}] if git else []
    # Renaming a folder on the way to a fixed one would give that another path
    ways = {parent for path in fixed for parent in path.parents if parent.is_relative_to(work)} | set(writable)
    direnv = [work / file for file in DIRENV] if (work / ".envrc").exists() else []
    protected = " ".join([
        named(RUNS_OUTSIDE, *(folder for folder in writable if not (scratch_git and folder == tmp))),
        under(*fixed),
        *(f"(literal {quote(path)})" for path in direnv),
    ])
    shared = [*(HOME / ".config/git" / file for file in ("config", "local", "ignore", "attributes")), HOME / ".agents/skills", *(HOME / ".cargo" / part for part in ("registry", "git", "config.toml"))]
    # pi saves long output here and tells the model to read it. xcrun_db is where Apple's tools are; it stays read-only,
    # because it also decides which git and swift run outside
    shared_tmp = f'(regex #"^{MAC_TMP}/(pi-(bash|output)-[^/]+|xcrun_db)$")'
    return PROFILE.format(
        read=under(work, home, tmp, cache, *([git] if git else []), *shared) + " " + shared_tmp,
        write=under(work, home, tmp, cache),
        secrets=named(f"(/.*)?{SECRETS}", *writable),
        protected=protected,
        ways=" ".join(f"(literal {quote(path)})" for path in ways),
        ports="\n".join(f'(allow network-outbound (remote ip "localhost:{port}"))' for port in ports),
        marker=marker,
    )


class Watcher(threading.Thread):
    """Kills what grows past the limit and, at the end or when the program that started box is gone, everything inside.

    macOS has no memory limit that child programs inherit, and a test of a wrong answer once took 138 GB.
    ponytail: looks four times a second, so a program can overshoot by what it allocates in that time.
    """

    def __init__(self, marker, limit_gb):
        super().__init__(daemon=True)
        self.marker, self.limit, self.done = marker.encode(), limit_gb * 2**30, threading.Event()
        self.parent = os.getppid()
        self.lib = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
        self.lib.sandbox_check.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int]  # the rest is variadic

    def may_look_up(self, pid, name):
        by_name, quietly = 2, 0x40000000
        return self.lib.sandbox_check(pid, b"mach-lookup", by_name | quietly, ctypes.c_char_p(name)) == 0

    def inside(self):
        """Programs in this box, daemons included. A program outside may look up both names, or neither.

        The name nobody in a box may look up goes first: a program that enters another box between the two questions would
        otherwise pass for one of ours, and be killed.
        """
        pids = (ctypes.c_int * 20000)()
        count = self.lib.proc_listallpids(pids, ctypes.sizeof(pids))
        return (p for p in pids[:count] if p > 0 and not self.may_look_up(p, self.marker + b".x") and self.may_look_up(p, self.marker))

    def size(self, pid):
        usage = (ctypes.c_uint64 * 64)()
        return usage[9] if self.lib.proc_pid_rusage(pid, 0, usage) == 0 else 0  # ri_phys_footprint

    def free_percent(self):
        level, size = ctypes.c_int(100), ctypes.c_size_t(4)
        self.lib.sysctlbyname(b"kern.memorystatus_level", ctypes.byref(level), ctypes.byref(size), None, 0)
        return level.value

    def run(self):
        while not self.done.wait(0.25):
            if os.getppid() != self.parent:
                return self.clear()
            sizes = {pid: self.size(pid) for pid in self.inside()}
            too_big = [pid for pid, size in sizes.items() if size > self.limit]
            if not too_big and self.free_percent() < 8:
                # A small one, such as pi itself, is not what fills the Mac
                too_big = [pid for pid, size in sizes.items() if size > 2**30 and size == max(sizes.values())]
            for pid in too_big:
                kill(pid)
                print(f"box: killed program {pid} at {sizes[pid] / 2**30:.1f} GB (limit {self.limit / 2**30:g} GB, or a Mac almost out of memory)", file=sys.stderr, flush=True)

    def clear(self):
        """False when something keeps starting new programs faster than they can be killed."""
        self.done.set()
        end = time.monotonic() + 10
        while time.monotonic() < end:
            found = [kill(pid) for pid in self.inside()]  # each at once, before it can start another
            if not found:
                return True
        return False


def kill(pid):
    try:
        os.kill(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


def main():
    parser = argparse.ArgumentParser(prog="box", usage=__doc__.split("Usage: ")[1].split("\n")[0])
    parser.add_argument("--port", type=int, action="append", default=[], help="let it reach this port on this Mac")
    parser.add_argument("--env", action="append", default=[], metavar="NAME", help="pass this variable too")
    parser.add_argument("--memory", type=float, default=8, metavar="GB", help="kill a program over this size (default 8)")
    parser.add_argument("--scratch-git", action="store_true", help="allow whole repos in its temp folder. One could be moved into the worktree, so use it only for repos whose tests need it")
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if not args.command:
        parser.error("no command")

    cwd = pathlib.Path(os.path.realpath(os.getcwd()))
    work, git = find_repo(cwd)
    if HOME.is_relative_to(work) or work in (HOME / ".cache", HOME / ".config", HOME / "Library"):
        sys.exit(f"box: {work} holds far more than one project. Start in a repo or a project folder.")
    if re.search(SECRETS, str(work), re.IGNORECASE):
        sys.exit(f"box: {work} is a place for secrets")

    def name(path):
        return f"{path.name}-{hashlib.sha256(str(path).encode()).hexdigest()[:10]}"

    project = git.parent if git and git.name == ".git" else git or work
    home = HOME / ".cache/box" / name(project)
    suffix = f"box-{name(work)}"
    tmp, cache = MAC_TMP / suffix, MAC_CACHE / suffix
    for folder in (home, tmp, cache):
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)

    def reachable(folder):
        real = pathlib.Path(os.path.realpath(folder))
        return real.is_relative_to(work) or not real.is_relative_to("/Users")

    env = {key: value for key, value in os.environ.items() if ENV.fullmatch(key) or key in args.env}
    env |= {
        # A shell stops at the first match, even one it may not run
        "PATH": ":".join([WRAPPERS, *filter(reachable, os.environ.get("PATH", "/usr/bin:/bin").split(":"))]),
        "BOX": "1",
        "HOME": str(home),
        "CFFIXED_USER_HOME": str(home),  # Foundation asks the user database, not HOME
        "TMPDIR": f"{tmp}/",
        "DIRHELPER_USER_DIR_SUFFIX": suffix,  # the same for programs that ask macOS for the temp folder
        "CARGO_HOME": str(HOME / ".cargo"),  # another path would rebuild every crate; crates are fetched outside
        "CARGO_NET_OFFLINE": "true",
        "GIT_CONFIG_GLOBAL": str(HOME / ".config/git/config"),
        "GIT_OPTIONAL_LOCKS": "0",
        "GIT_CONFIG_COUNT": "1",
        "GIT_CONFIG_KEY_0": "core.fsmonitor",
        "GIT_CONFIG_VALUE_0": "false",
    }

    marker = f"box.{uuid.uuid4().hex}"
    profile = build_profile(work, git, home, tmp, cache, args.port, marker, args.scratch_git)
    watcher = Watcher(marker, args.memory)
    stopped, child = [], None

    def stop(number, _frame):
        stopped.append(number)
        if child:
            child.kill()  # it may not be in the box yet
        for pid in watcher.inside():
            kill(pid)

    for number in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP, signal.SIGQUIT):
        signal.signal(number, stop)
    # Its own session, or a program inside could type into the terminal that box runs in
    child = subprocess.Popen(["/usr/bin/sandbox-exec", "-p", profile, *args.command], env=env, start_new_session=True)
    if stopped:
        child.kill()
    watcher.start()
    code = child.wait()
    if not watcher.clear():
        print("box: programs in it are still running and could not all be stopped", file=sys.stderr)
        code = code or 1
    sys.exit(128 + stopped[0] if stopped else 128 - code if code < 0 else code)


if __name__ == "__main__":
    main()
