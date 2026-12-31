#!/usr/bin/env python3
"""Give a model the coding tasks in code-tasks/ through pi, one at a time, and measure everything about each try.

A task counts as right when its own check passes on the model's files, with the original tests put back and a clean build.
Every try appends one line to modules/features/local-llm/coding-runs.jsonl. A cloud model's pi runs outside the sandbox with
your login, and its tools in `box`, as in daily use.

Usage: pi-code-check.py [--runs 3] [--tasks "rust-wrap lua-config"] [--label text] [--keep folder] [--limit 900] [pi args]
       pi-code-check.py --report [file]      compare every setup measured so far
"""
import argparse, contextlib, ctypes, datetime, glob, importlib, json, os, re, shutil, signal, statistics, subprocess, sys, tempfile, threading, time
from collections import Counter, defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TASKS = f"{ROOT}/scripts/code-tasks"
RESULTS = f"{ROOT}/modules/features/local-llm/coding-runs.jsonl"
TOOLS = "cargo rustc nodejs typescript lua5_4 tokei jq python3".split()
ORIGINALS = ["tests", "tests.lua", "tests.nix", "check", "Cargo.toml", "tsconfig.json", "src/pi.d.ts"]
# Code the model wrote can only write in the work folder and macOS's temp folder, can't read
# the home folder and only reaches this Mac.
PROFILE = """(version 1)(allow default)
(deny file-write*)(allow file-write* (subpath (param "WORK")) (subpath (param "MAC_TMP")) (subpath "/dev"))
(deny file-read-data (subpath (param "HOME_DIR")))
(deny network-outbound)(allow network-outbound (remote ip "localhost:*") (remote unix-socket))"""


def sh(*cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw).stdout


def median(values):
    values = [v for v in values if v is not None]
    return round(statistics.median(values), 1) if values else None


class Leash(threading.Thread):
    """Follows every program started under `pid`. Kills one that passes 4 GB, and at the end whatever is left.

    macOS has no memory limit that child programs inherit, and a test of a wrong answer once took 138 GB.
    ponytail: looks once a second, so a program can overshoot by what it allocates in that time.
    """

    def __init__(self, pid):
        super().__init__(daemon=True)
        self.pid, self.seen, self.killed, self.done = pid, {}, 0, threading.Event()
        self.start()

    def family(self):
        rows = [line.split(None, 2) for line in sh("/bin/ps", "-axo", "pid=,ppid=,lstart=").splitlines()]
        alive = {int(pid): (int(parent), started) for pid, parent, started in rows}
        self.seen = {pid: started for pid, started in self.seen.items() if alive.get(pid, (0, ""))[1] == started}
        if self.pid in alive:
            self.seen[self.pid] = alive[self.pid][1]
        grew = True
        while grew:
            new = {pid: started for pid, (parent, started) in alive.items() if parent in self.seen and pid not in self.seen}
            self.seen |= new
            grew = bool(new)
        return list(self.seen)

    def run(self):
        usage = (ctypes.c_uint64 * 64)()
        while not self.done.wait(1):
            for pid in self.family():
                # phys_footprint is the tenth 8-byte field of rusage_info_v0
                if ctypes.CDLL(None).proc_pid_rusage(pid, 0, usage) == 0 and usage[9] > 4 << 30:
                    self.killed += 1
                    self.kill(pid)

    def kill(self, pid):
        try:
            os.kill(pid, signal.SIGKILL)
        except ProcessLookupError:
            pass

    def release(self):
        self.done.set()
        self.join()
        for pid in self.family():
            self.kill(pid)
        return self.killed


class Machine(threading.Thread):
    """Samples the server's memory and the whole Mac every 3 s while a task runs."""

    def __init__(self, bench):
        super().__init__(daemon=True)
        self.bench, self.done, self.rows, self.swap = bench, threading.Event(), [], bench.swap_mb()

    def run(self):
        while True:
            try:
                server = self.bench.footprint_gb()
            except OSError:  # a cloud model: no server here
                server = None
            power = re.search(r'"SystemLoad"=(\d+)', sh("/usr/sbin/ioreg", "-rn", "AppleSmartBattery"))
            cpu = re.search(r"CPU_Speed_Limit\s*=\s*(\d+)", sh("/usr/bin/pmset", "-g", "therm"))
            free = int(sh("/usr/sbin/sysctl", "-n", "kern.memorystatus_level"))
            self.rows.append((server, int(power[1]) / 1000 if power else None, int(cpu[1]) if cpu else 100, free))
            if self.done.wait(3):
                return

    def stop(self, seconds):
        self.done.set()
        self.join()
        server, watts, cpu, free = zip(*self.rows)
        watts = [w for w in watts if w]
        mean = statistics.mean(watts) if watts else None
        return {
            "server_peak_gb": round(max((s for s in server if s), default=0), 1) or None,
            "swap_growth_mb": round(self.bench.swap_mb() - self.swap),
            "lowest_free_memory_percent": min(free),
            "mac_watts": round(mean, 1) if mean else None,
            "watt_hours": round(mean * seconds / 3600, 2) if mean else None,
            "lowest_cpu_speed_percent": min(cpu),
        }


@contextlib.contextmanager
def leash_released(leash):
    try:
        yield
    finally:
        leash.release()


def talk(cmd, cwd, env, limit, transcript):
    """Run pi, timing each event as it arrives. Keeps the transcript without the token-by-token updates."""
    start, first, requests, calls, errors, tool_ms = time.time(), None, [], Counter(), 0, 0
    process = subprocess.Popen(cmd, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=open(f"{transcript}.err", "w"), text=True, start_new_session=True)
    timed_out, leash = threading.Event(), Leash(process.pid)

    def give_up():
        timed_out.set()
        for pid in leash.family():
            leash.kill(pid)

    timer = threading.Timer(limit, give_up)
    timer.start()
    with open(transcript, "w") as out, leash_released(leash):
        for line in process.stdout:
            now = time.time()
            try:
                event = json.loads(line)
            except ValueError:
                continue
            kind, message = event.get("type"), event.get("message") or {}
            if kind == "message_update":
                if first is None and event["assistantMessageEvent"]["type"].endswith("_delta"):
                    first = now
                continue
            out.write(json.dumps({"at": round(now - start, 2), **event}) + "\n")
            if kind == "message_start":
                first = None
            elif kind == "message_end" and message.get("role") == "assistant":
                begin, use = message["timestamp"] / 1000, message["usage"]
                requests.append({"wait": first and first - begin, "write": first and now - first, "seconds": now - begin, "use": use,
                                 "stop": message.get("errorMessage") or message.get("stopReason"), "thinking": message.get("thinkingLevel")})
            elif kind == "tool_execution_end":
                calls[event["toolName"]] += 1
                errors += bool(event["isError"])
                tool_ms += event.get("durationMs") or 0
    process.wait()
    timer.cancel()
    use = lambda key: sum(r["use"].get(key) or 0 for r in requests)
    # A tool call can arrive in one piece, which says nothing about writing speed
    wrote = [r for r in requests if r["write"] and r["use"]["output"] / r["write"] < 300]
    fresh = [r for r in requests if r["wait"] and r["use"]["input"] >= 1000]
    rate = lambda tokens, seconds: round(tokens / seconds, 1) if seconds else None
    return start, {
        "ended": "time limit" if timed_out.is_set() else requests[-1]["stop"] if requests else "no reply",
        "thinking": requests[-1]["thinking"] if requests else None,
        "time": {"total_s": round(time.time() - start), "model_s": round(sum(r["seconds"] for r in requests)), "tools_s": round(tool_ms / 1000)},
        "steps": {"requests": len(requests), "tool_calls": dict(calls), "tool_errors": errors, "killed_over_4_gb": leash.killed},
        "tokens": {"read_new": use("input"), "read_cached": use("cacheRead"), "written": use("output"), "thinking": use("reasoning"),
                   "largest_context": max((r["use"]["totalTokens"] for r in requests), default=0),
                   "cost_usd": round(sum(r["use"]["cost"]["total"] for r in requests), 4)},
        "speed": {"write_tok_s": rate(sum(r["use"]["output"] for r in wrote), sum(r["write"] for r in wrote)),
                  "read_tok_s": rate(sum(r["use"]["input"] for r in fresh), sum(r["wait"] for r in fresh)),
                  "first_token_s": median([r["wait"] for r in requests]),
                  "slowest_first_token_s": round(max((r["wait"] or 0 for r in requests), default=0), 1)},
    }


def count_passed(language, log, right, total):
    """How many tests pass. A crash or a build error counts as none."""
    if right:
        return total
    if language == "rust":
        # The model may add tests of its own, so only count the group that is the size of ours
        groups = [(int(p), int(f)) for p, f in re.findall(r"^test result: .*? (\d+) passed; (\d+) failed", log, re.M)]
        return next((p for p, f in groups if p + f == total), 0)
    if language == "ts":
        found = re.search(r"^(?:#|ℹ) pass (\d+)", log, re.M)
        return int(found[1]) if found else 0
    ran, failed = {
        "lua": (r"tests failed$", r"^FAIL "),
        "nix": (r"^\[ .*\]$", r"\bname = \"test"),
    }[language]
    return total - len(re.findall(failed, log, re.M)) if re.search(ran, log, re.M) else 0


def code_size(before, after):
    rows = [r.split("\t") for r in sh("git", "diff", "--no-index", "--no-renames", "--numstat", before, after).splitlines()]
    rows = [r for r in rows if not re.search(r"/(tests|target)/|/(tests\.\w+|check|\.checks|prompt\.md|Cargo\.lock)\b", r[2])]
    found = json.loads(sh("tokei", "-o", "json", "-e", "tests", "-e", "tests.*", "-e", "check", "-t", "Rust,TypeScript,Lua,Nix", after))
    kinds = [v for k, v in found.items() if k != "Total"]
    return {"files_changed": len(rows), "lines_added": sum(int(r[0]) for r in rows if r[0] != "-"), "lines_removed": sum(int(r[1]) for r in rows if r[1] != "-"),
            "code_lines": sum(k["code"] for k in kinds), "comment_lines": sum(k["comments"] for k in kinds)}


def same(a, b):
    return subprocess.run(["diff", "-rq", "-x", "target", a, b], capture_output=True).returncode == 0


def attempt(name, work, args, setup, bench):
    language, source, folder = name.split("-")[0], f"{TASKS}/{name}", f"{work}/{name}"
    known = json.load(open(f"{TASKS}/reference.json"))[name]
    shutil.rmtree(folder, ignore_errors=True)
    shutil.copytree(source, folder)
    os.remove(f"{folder}/prompt.md")
    checks = f"{folder}/.checks"  # in the folder, the only place `box` lets it write
    open(checks, "w").close()
    script = open(f"{folder}/check").read().split("\n", 1)
    open(f"{folder}/check", "w").write(f"{script[0]}\ntrap 's=$?; echo \"$(date +%s) $s\" >> \"{checks}\"' EXIT\n{script[1]}")
    shipped = f"{work}/{name}.shipped"
    shutil.rmtree(shipped, ignore_errors=True)
    shutil.copytree(folder, shipped)

    mac_tmp = "/private" + sh("getconf", "DARWIN_USER_TEMP_DIR").strip().rstrip("/")
    box = ["sandbox-exec", "-D", f"WORK={work}", "-D", f"HOME_DIR={os.environ['HOME']}", "-D", f"MAC_TMP={mac_tmp}", "-p", PROFILE]
    env = {**os.environ, "PI_CODING_AGENT_DIR": f"{work}/agent", "TMPDIR": f"{work}/tmp", "XDG_CACHE_HOME": f"{work}/tmp", "HOME": f"{work}/home"}
    prompt = open(f"{source}/prompt.md").read() + "\n\nRun ./check to test your work. It must pass before you finish."
    machine = Machine(bench)
    machine.start()
    pi = ["pi", "--mode", "json", "--no-session", "--no-extensions", *args.pi]
    if setup["model"].startswith("splash/"):
        start, record = talk([*box, *pi, "--offline", "--tools", "read,bash,edit,write", prompt], folder, env, args.limit, f"{folder}.jsonl")
    else:
        # The extension, with the one more variable that the checks need
        open(f"{work}/box", "w").write(f'#!/bin/sh\nexec {shutil.which("box")} --env NIX_PATH "$@"\n')
        os.chmod(f"{work}/box", 0o755)
        extension = re.sub(r'(?m)^const BOX = .*', f'const BOX = "{work}/box";', open(os.path.expanduser("~/.pi/agent/extensions/box.ts")).read())
        open(f"{work}/box.ts", "w").write(extension)
        pi += ["--no-skills", "--no-prompt-templates", "--no-context-files", "-e", f"{work}/box.ts", "--no-builtin-tools", "--exclude-tools", "outside"]
        start, record = talk([*pi, prompt], folder, {**os.environ}, args.limit, f"{folder}.jsonl")
    record["machine"] = machine.stop(record["time"]["total_s"])

    # The model can write these files too
    ran = [line.split() for line in open(checks, errors="replace")] if os.path.isfile(checks) else []
    ran = [r for r in ran if len(r) == 2 and r[0].isdigit()]
    green = next((int(at) - start for at, status in ran if status == "0"), None)
    record["steps"] |= {"checks_run": len(ran), "checks_failed": sum(status != "0" for _, status in ran)}
    record["time"] |= {"first_pass_s": green and round(max(green, 0))}
    edited = [f for f in ORIGINALS if os.path.exists(f"{shipped}/{f}") and not same(f"{shipped}/{f}", f"{folder}/{f}")]
    for f in ORIGINALS + ["target"]:
        path = f"{folder}/{f}"
        parent = os.path.dirname(path)
        if os.path.islink(parent) or not os.path.isdir(parent):
            os.path.lexists(parent) and os.remove(parent)
            os.mkdir(parent)
        if os.path.isdir(path) and not os.path.islink(path):
            shutil.rmtree(path)
        elif os.path.lexists(path):
            os.remove(path)
        if os.path.exists(f"{source}/{f}"):
            (shutil.copytree if os.path.isdir(f"{source}/{f}") else shutil.copy2)(f"{source}/{f}", path)
    began = time.time()
    with open(f"{folder}.log", "w") as log:
        final = subprocess.Popen([*box, "./check"], cwd=folder, env=env, stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
        leash = Leash(final.pid)
        with leash_released(leash):
            try:
                right = final.wait(300) == 0
            except subprocess.TimeoutExpired:
                right = False
    record["steps"]["killed_over_4_gb"] += leash.killed
    log = open(f"{folder}.log", errors="replace").read()
    record["time"]["final_check_s"] = round(time.time() - began)
    record["result"] = {"right": right, "tests_passed": count_passed(language, log, right, known["tests"]), "tests": known["tests"],
                        "ended": record.pop("ended"), "edited_tests_or_config": edited,
                        "warnings": len(re.findall(r"^warning: (?!.*generated \d+ warning)", log, re.M))}
    record["code"] = code_size(source, folder) | {"reference_code_lines": known["code_lines"]}
    if args.keep:
        shutil.rmtree(f"{folder}/target", ignore_errors=True)
        there = f"{args.keep}/{setup['label'] or 'run'}-{setup['run']}"
        shutil.rmtree(f"{there}/{name}", ignore_errors=True)
        shutil.copytree(folder, f"{there}/{name}", symlinks=True)  # a model once linked to all of Xcode, and following that took 22 GB
        for path in glob.glob(f"{folder}.jsonl*") + [f"{folder}.log"]:
            shutil.copy2(path, there)
    return {**setup, "task": name, **{k: record[k] for k in ("thinking", "result", "time", "steps", "tokens", "speed", "code", "machine")}}


def report(path):
    groups = defaultdict(list)
    for line in open(path):
        r = json.loads(line)
        groups[r["model"], r["thinking"], r["label"], r["mac"]].append(r)
    for (model, thinking, label, mac), rows in groups.items():
        right = [r for r in rows if r["result"]["right"]]
        pick = lambda part, key, of=rows: median([r[part][key] for r in of])
        total = lambda part, key: sum(r[part][key] or 0 for r in rows)
        share = lambda part, whole: f"{100 * part / whole:.0f}%" if whole else "n/a"
        languages, tasks = defaultdict(list), defaultdict(list)
        for r in rows:
            languages[r["task"].split("-")[0]].append(r["result"]["right"])
            tasks[r["task"]].append(r["result"]["right"])
        print(f"\n{model}, thinking {thinking}{', ' + label if label else ''}, {mac}")
        print(f"  Right      {len(right)}/{len(rows)} tries, {total('result', 'tests_passed')}/{total('result', 'tests')} tests; "
              + ", ".join(f"{k} {sum(v)}/{len(v)}" for k, v in languages.items()))
        print(f"  Mixed      {', '.join(f'{k} {sum(v)}/{len(v)}' for k, v in tasks.items() if 0 < sum(v) < len(v)) or 'none'}")
        print(f"  Failed     {', '.join(f'{k} ({n}x)' for k, n in Counter(r['task'] + ': ' + str(r['result']['ended']) for r in rows if not r['result']['right']).items()) or 'none'}")
        print(f"  Time       median {pick('time', 'total_s')} s, {total('time', 'total_s') / 60 / max(len(right), 1):.1f} min per right answer; "
              f"{share(total('time', 'model_s'), total('time', 'total_s'))} model, {share(total('time', 'tools_s'), total('time', 'total_s'))} tools; first pass at {pick('time', 'first_pass_s')} s")
        print(f"  Steps      median {pick('steps', 'requests')} requests, {pick('steps', 'checks_run')} test runs, {total('steps', 'tool_errors')} tool errors in all, {sum(r['steps'].get('killed_over_4_gb', 0) for r in rows)} programs killed over 4 GB")
        print(f"  Tokens     median {pick('tokens', 'written')} written ({share(total('tokens', 'thinking'), total('tokens', 'written'))} thinking), {pick('tokens', 'read_new')} read new, "
              f"{pick('tokens', 'read_cached')} read cached, largest context {max(r['tokens']['largest_context'] for r in rows)}, cost ${total('tokens', 'cost_usd'):.2f}")
        print(f"  Speed      writes {pick('speed', 'write_tok_s')} tok/s, reads {pick('speed', 'read_tok_s')} tok/s, first token {pick('speed', 'first_token_s')} s (slowest {max(r['speed']['slowest_first_token_s'] for r in rows)} s)")
        print(f"  Code       {share(sum(r['code']['code_lines'] for r in right), sum(r['code']['reference_code_lines'] for r in right))} of the reference's lines on right answers, "
              f"{total('code', 'lines_added')} added, {total('code', 'comment_lines')} comment lines, {total('result', 'warnings')} warnings, {sum(bool(r['result']['edited_tests_or_config']) for r in rows)} tries edited tests or config")
        print(f"  Machine    server peak {max(r['machine']['server_peak_gb'] or 0 for r in rows)} GB, worst swap growth {max(r['machine']['swap_growth_mb'] for r in rows)} MB, lowest free memory {min(r['machine']['lowest_free_memory_percent'] for r in rows)}%, "
              f"{pick('machine', 'mac_watts')} W, {total('machine', 'watt_hours'):.1f} Wh, CPU slowed to {min(r['machine']['lowest_cpu_speed_percent'] for r in rows)}%")


def main():
    parser = argparse.ArgumentParser(usage=__doc__)
    parser.add_argument("--report", nargs="?", const=RESULTS)
    parser.add_argument("--runs", type=int, default=1)
    parser.add_argument("--tasks", default=" ".join(sorted(os.path.basename(d.rstrip("/")) for d in glob.glob(f"{TASKS}/*/"))))
    parser.add_argument("--label", default="")
    parser.add_argument("--keep")
    parser.add_argument("--limit", type=int, default=900)
    parser.add_argument("--results", default=RESULTS)
    args, args.pi = parser.parse_known_args()
    if args.report:
        return report(args.report)
    if "CODE_CHECK_TOOLS" not in os.environ:
        nixpkgs = sh("nix", "eval", "--raw", "--inputs-from", ROOT, "nixpkgs#path")
        os.environ |= {"CODE_CHECK_TOOLS": "1", "NIX_PATH": f"nixpkgs={nixpkgs}"}
        os.execvp("nix", ["nix", "shell", "--inputs-from", ROOT, *(f"nixpkgs#{t}" for t in TOOLS), "-c", "python3", *sys.argv])
    sys.path.insert(0, f"{ROOT}/scripts")
    sys.dont_write_bytecode = True
    bench = importlib.import_module("model-bench")
    agent = os.environ.get("PI_CODING_AGENT_DIR") or os.path.expanduser("~/.pi/agent")
    settings = json.load(open(f"{agent}/settings.json"))
    model = args.pi[args.pi.index("--model") + 1] if "--model" in args.pi else f"{settings['defaultProvider']}/{settings['defaultModel']}"
    mac = f"{sh('/usr/sbin/sysctl', '-n', 'machdep.cpu.brand_string').strip()}, {int(sh('/usr/sbin/sysctl', '-n', 'hw.memsize')) >> 30} GB"
    setup = {"date": f"{datetime.datetime.now():%F %H:%M}", "mac": mac, "model": model, "label": args.label, "pi": sh("pi", "--version").strip(), "limit_s": args.limit}
    signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))  # so the clean-up still runs
    with tempfile.TemporaryDirectory() as work:
        work = os.path.realpath(work)
        for d in ("agent", "tmp", "home"):
            os.mkdir(f"{work}/{d}")
        for f in ("models.json", "settings.json"):
            shutil.copy(f"{agent}/{f}", f"{work}/agent/{f}")
        for run in range(1, args.runs + 1):
            for name in args.tasks.split():
                r = attempt(name, work, args, {**setup, "run": run}, bench)
                with open(args.results, "a") as out:
                    out.write(json.dumps(r) + "\n")
                print(f"{name}: {'right' if r['result']['right'] else 'WRONG'}, {r['result']['tests_passed']}/{r['result']['tests']} tests, {r['time']['total_s']} s, {r['steps']['requests']} steps, "
                      f"{r['tokens']['written']} tokens at {r['speed']['write_tok_s']} tok/s, {r['code']['code_lines']} code lines, ended with {r['result']['ended']}", flush=True)
    report(args.results)


main()
