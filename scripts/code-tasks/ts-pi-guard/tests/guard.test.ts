import assert from "node:assert/strict";
import { homedir } from "node:os";
import { test } from "node:test";
import guard from "../src/guard.ts";

function setup({ cwd = "/work/app", hasUI = true, answer = async () => true } = {}) {
  const handlers = new Map<string, Function>();
  const asked: string[][] = [];
  const said: unknown[][] = [];
  let command: Function = () => assert.fail("no /guard command");
  guard({
    on: (event: string, handler: Function) => handlers.set(event, handler),
    registerCommand: (name: string, options: { handler: Function }) => { assert.equal(name, "guard"); command = options.handler; },
  } as never);
  const ctx = {
    cwd, hasUI,
    ui: { confirm: async (...a: string[]) => { asked.push(a); return answer(); }, notify: (...a: unknown[]) => { said.push(a); } },
  };
  /** The reason it was blocked, or undefined when it may run. */
  const call = async (toolName: string, input: object): Promise<string | undefined> => {
    const r = await handlers.get("tool_call")?.({ type: "tool_call", toolCallId: "1", toolName, input }, ctx);
    if (r?.block) return r.reason;
  };
  return {
    asked, said, call,
    bash: (command: string) => call("bash", { command }),
    write: (path: string) => call("write", { path, content: "" }),
    guard: (args: string) => command(args, ctx),
    start: () => handlers.get("session_start")?.({ type: "session_start" }, ctx),
  };
}

test("files outside the project", async () => {
  const g = setup();
  for (const path of ["a.ts", "./src/../a.ts", "/work/app/x/y", "..a", "src/..b/c"]) assert.equal(await g.write(path), undefined, path);
  for (const path of ["../a.ts", "/etc/hosts", "/work/app2/a", "x/../../b", "~/a", "/work"]) {
    assert.equal(await g.write(path), `${path} is outside the project`);
    assert.equal(await g.call("edit", { path }), `${path} is outside the project`);
  }
  assert.equal(await g.write("../.env"), "../.env is outside the project");
  assert.equal(await setup({ cwd: homedir() }).write("~/notes.md"), undefined);
  assert.equal(await g.call("write", {}), "missing path");
  assert.equal(await g.call("read", { path: "/etc/hosts" }), undefined);
});

test("protected files", async () => {
  const g = setup({ cwd: "/work/.git/app" });
  for (const path of [".git/config", "a/node_modules/b.js", ".env", "x/.env.local", "/work/.git/app/.git", "a/../.env"])
    assert.equal(await g.write(path), `${path} is protected`);
  for (const path of [".gitignore", "env", ".envrc", "a/my.env", ".env.d/x", "node_modules2/a"]) assert.equal(await g.write(path), undefined, path);
});

test("risky commands", async () => {
  const risky = [
    "sudo ls", "rm -rf x", "rm -r -f x", "rm x -vfR", "rm --recursive --force x", "rm -f --recursive x", "cd a && rm -rf b", "true;rm -rf b",
    "ls | sudo tee x", "ls\nrm -rf x", "A=1 B=2 rm -rf x", "/bin/rm -rf x", "git push --force", "git push -f origin main",
    "git push origin --force-with-lease=main", "a&sudo b", "  sudo\tx",
  ];
  const fine = ["rm -r x", "rm -f x", "rm x-rf", "echo sudo", "git push", "git push origin fix-f", "git log --force", "pseudo rm", "rm --recursive x", "rmdir -rf", "", "ls || true"];
  for (const command of risky) {
    assert.equal(await setup({ hasUI: false }).bash(command), `needs approval: ${command}`);
    const g = setup();
    assert.equal(await g.bash(command), undefined);
    assert.deepEqual(g.asked, [["Run this?", command]]);
  }
  for (const command of fine) {
    const g = setup();
    assert.equal(await g.bash(command), undefined);
    assert.deepEqual(g.asked, [], command);
  }
});

test("a yes is remembered for the session, a no is not", async () => {
  let yes = false;
  const g = setup({ answer: async () => yes });
  assert.equal(await g.bash("sudo a"), "refused by the user");
  yes = true;
  assert.equal(await g.bash("sudo a"), undefined);
  assert.equal(await g.bash("sudo a"), undefined);
  assert.equal(g.asked.length, 2);
  await g.bash("sudo  a");
  assert.equal(g.asked.length, 3);
  await g.start();
  await g.bash("sudo a");
  assert.equal(g.asked.length, 4);
});

test("overlapping calls share one dialog", async () => {
  for (const yes of [true, false]) {
    const g = setup({ answer: () => new Promise((r) => setTimeout(r, 5, yes)) });
    const reason = yes ? undefined : "refused by the user";
    assert.deepEqual(await Promise.all([g.bash("sudo a"), g.bash("sudo a"), g.bash("sudo b")]), [reason, reason, reason]);
    assert.equal(g.asked.length, 2);
  }
});

test("a yes from before a new session doesn't count in it", async () => {
  let reply: (yes: boolean) => void = () => {};
  const g = setup({ answer: () => new Promise((r) => { reply = r; }) });
  const first = g.bash("sudo a");
  await new Promise((r) => setTimeout(r, 1));
  await g.start();
  reply(true);
  await first;
  const second = g.bash("sudo a");
  await new Promise((r) => setTimeout(r, 1));
  assert.equal(g.asked.length, 2);
  reply(false);
  assert.equal(await second, "refused by the user");
});

test("/guard", async () => {
  const g = setup({ hasUI: false });
  await g.guard("");
  await g.guard(" off ");
  assert.equal(await g.bash("sudo a"), undefined);
  assert.equal(await g.write("/etc/hosts"), undefined);
  await g.guard("status");
  await g.guard("of");
  await g.start();
  assert.equal(await g.bash("sudo a"), "needs approval: sudo a");
  await g.guard("off");
  await g.guard("on");
  assert.equal(await g.write("/etc/hosts"), "/etc/hosts is outside the project");
  const usage = ["usage: /guard [on|off|status]", "error"];
  const on = ["guard is on", "info"], off = ["guard is off", "info"];
  assert.deepEqual(g.said, [on, off, off, usage, off, on]);
});
