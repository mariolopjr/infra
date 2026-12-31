#!/usr/bin/env python3
"""Time the local model: prefill, decode and the first token of a follow-up turn, plus memory and swap.

Usage: model-bench.py [model] [prompt tokens...]   (default: the served model, 8000 32000)
"""
import json, re, subprocess, sys, threading, time, urllib.request, uuid

URL = "http://localhost:8000/v1"
HEADERS = {"Authorization": "Bearer local", "Content-Type": "application/json"}


def sh(*cmd):
    return subprocess.run(cmd, capture_output=True, text=True).stdout


def swap_mb():
    return float(re.search(r"used = ([\d.]+)M", sh("/usr/sbin/sysctl", "vm.swapusage"))[1])


def footprint_gb():
    """Physical footprint of the server and its child processes; ps misses Metal memory."""
    pids = sh("/usr/sbin/lsof", "-nP", "-tiTCP:8000", "-sTCP:LISTEN").split()
    for pid in pids:
        pids += sh("/usr/bin/pgrep", "-P", pid).split()
    total = 0
    for pid in pids:
        m = re.search(r"phys_footprint: ([\d.]+) (\w+)", sh("/usr/bin/footprint", "-p", pid))
        total += float(m[1]) * {"KB": 1e-6, "MB": 1e-3, "GB": 1}[m[2]] if m else 0
    return total


def ask(model, *turns):
    body = {
        "model": model, "stream": True, "stream_options": {"include_usage": True}, "max_tokens": 200,
        "temperature": 0, "chat_template_kwargs": {"enable_thinking": False},
        "messages": [{"role": ("user", "assistant")[i % 2], "content": t} for i, t in enumerate(turns)],
    }
    start, first, usage, reply = time.time(), None, {}, ""
    request = urllib.request.Request(URL + "/chat/completions", json.dumps(body).encode(), HEADERS)
    with urllib.request.urlopen(request, timeout=1800) as response:
        for line in response:
            if not line.startswith(b"data: {"):
                continue
            event = json.loads(line[6:])
            usage = event.get("usage") or usage
            for c in event.get("choices", []):  # some models always think first
                reply += c["delta"].get("content") or c["delta"].get("reasoning_content") or ""
            if first is None and reply:
                first = time.time()
    end = time.time()
    return first - start, usage["prompt_tokens"], usage["completion_tokens"] / (end - first), reply


def main():
    args = sys.argv[1:]
    model = args.pop(0) if args and not args[0].isdigit() else None
    if model is None:
        with urllib.request.urlopen(urllib.request.Request(URL + "/models", headers=HEADERS)) as r:
            model = json.load(r)["data"][0]["id"]
    source = open(__file__).read()
    ask(model, "Say hi.")  # load the model
    swap, peak, done = swap_mb(), [footprint_gb()], threading.Event()

    def watch():
        while not done.wait(1):
            peak.append(footprint_gb())

    threading.Thread(target=watch, daemon=True).start()
    for size in map(int, args or ["8000", "32000"]):
        # A fresh prefix, so nothing is cached. About 3.4 characters a token for this file.
        text = f"{uuid.uuid4()}\n" + (source * 100)[: int(size * 3.4)] + "\nExplain this program in detail."
        ttft, tokens, decode, reply = ask(model, text)
        warm, *_ = ask(model, text, reply, "Now list its functions.")
        print(f"{model} {tokens} tokens: prefill {tokens / ttft:.0f} tok/s ({ttft:.1f} s), "
              f"decode {decode:.1f} tok/s, next turn's first token {warm:.1f} s", flush=True)
    done.set()
    print(f"peak footprint {max(peak):.1f} GB, swap grew {swap_mb() - swap:.0f} MB")


if __name__ == "__main__":
    main()
