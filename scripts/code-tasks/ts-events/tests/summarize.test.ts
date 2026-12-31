import assert from "node:assert/strict";
import { test } from "node:test";
import { summarize } from "../src/summarize.ts";

async function* cut(text: string, size: number) {
  const bytes = new TextEncoder().encode(text);
  for (let i = 0; i < bytes.length; i += size) yield bytes.slice(i, i + size);
}
const run = (lines: (object | string)[], size = 1e9, end = "\n") =>
  summarize(cut(lines.map((l) => (typeof l === "string" ? l : JSON.stringify(l))).join(end), size));
const start = (id: string, time: number, name = "bash") => ({ type: "tool_start", id, name, time });
const stop = (id: string, time: number, isError = false) => ({ type: "tool_end", id, isError, time });
const say = (role: string, ...text: string[]) => ({
  type: "message_end", message: { role, content: text.map((t) => ({ type: "text", text: t })), usage: { input: 10, output: 2 } },
});

test("nothing", async () => {
  const empty = { turns: 0, tools: [], unfinished: [], tokens: { input: 0, output: 0 }, text: "", badLines: [] };
  assert.deepEqual(await run([]), empty);
  assert.deepEqual(await run(["", "", ""]), empty);
});

test("a session, whatever the chunk size and line ending", async () => {
  const lines = [
    { type: "session", version: 3 }, start("a", 100, "read"), start("b", 110), stop("b", 150, true), stop("a", 400), start("a", 500),
    say("user", "hi"), say("assistant", "né 🦀\u2028", "done\r"), { type: "turn_end" }, start("c", 600), { type: "turn_end" },
  ];
  for (const size of [1, 2, 3, 7, 1e9]) for (const end of ["\n", "\r\n"]) {
    assert.deepEqual(await run(lines, size, end), {
      turns: 2,
      tools: [{ id: "a", name: "read", ok: true, ms: 300 }, { id: "b", name: "bash", ok: false, ms: 40 }],
      unfinished: ["a", "c"], tokens: { input: 20, output: 4 }, text: "né 🦀\u2028done\r", badLines: [],
    });
  }
});

test("other parts and missing usage", async () => {
  const message = { role: "assistant", content: [{ type: "thinking", thinking: "hm" }, { type: "text", text: "a" }, { type: "toolCall" }] };
  const out = await run([say("assistant", "old"), { type: "message_end", message }]);
  assert.equal(out.text, "a");
  assert.deepEqual(out.tokens, { input: 10, output: 2 });
});

test("a later message without text clears it", async () => {
  assert.equal((await run([say("assistant", "old"), say("assistant"), say("toolResult", "x")])).text, "");
});

test("bad lines change nothing and are counted right", async () => {
  const out = await run([
    "{oops", "", "[1]", "null", '"turn_end"', { kind: "x" }, { type: 5 }, start("a", 0), start("a", 5), stop("z", 9),
    { type: "tool_end", id: "a", isError: "no", time: 3 }, { type: "tool_start", id: "b", time: 1 },
    { type: "message_end", message: { role: "assistant", content: [{ type: "text" }], usage: { input: 5, output: 5 } } },
    { type: "message_end", message: { role: "assistant", content: [{ type: "text", text: "x" }], usage: { input: 5 } } },
    { type: "message_end", message: { role: "assistant", content: "x" } }, { type: "message_end" }, stop("a", 20), stop("a", 30), '{"type":"turn_end"',
  ]);
  assert.deepEqual(out.badLines, [1, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15, 16, 18, 19]);
  assert.deepEqual(out.tools, [{ id: "a", name: "bash", ok: true, ms: 20 }]);
  assert.deepEqual([out.turns, out.text, out.tokens], [0, "", { input: 0, output: 0 }]);
});

test("ids that look like object properties", async () => {
  const out = await run([stop("constructor", 1), start("__proto__", 1), stop("__proto__", 2)]);
  assert.deepEqual([out.badLines, out.tools.length], [[1], 1]);
});
