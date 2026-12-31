/**
 * Loads .claude/rules/*.md the way Claude Code does: a rule with `paths:` when a matching file is first read or changed,
 * the others at the start.
 */
import { globSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join, matchesGlob, relative, resolve } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

type Rule = { file: string; root: string; globs: string[]; body: string };

/** `root` is the folder the rule's globs start from. */
function load(rules: string, root: string): Rule[] {
	return globSync("**/*.md", { cwd: rules }).map((name) => {
		const file = join(rules, name);
		const [, head = "", body] = readFileSync(file, "utf8").match(/^(?:---\n([\s\S]*?)\n---\n)?([\s\S]*)$/) ?? [];
		const list = head.match(/^paths:[ \t]*\n((?:[ \t]*-.*\n?)+)/m)?.[1] ?? "";
		const globs = [...list.matchAll(/^[ \t]*-[ \t]*["']?(.*?)["']?[ \t]*$/gm)].map((match) => match[1]);
		return { file, root, globs, body: body.trim() };
	});
}

const show = (rules: Rule[]) => rules.map((rule) => `<project-rule source="${rule.file}">\n${rule.body}\n</project-rule>`).join("\n");

export default function (pi: ExtensionAPI) {
	let rules: Rule[] = [];
	let shown = new Set<string>();

	const start = (cwd: string) => {
		rules = [...load(join(homedir(), ".claude/rules"), cwd), ...load(join(cwd, ".claude/rules"), cwd)];
		shown = new Set();
	};
	const fresh = (cwd: string, path: unknown) => {
		if (typeof path !== "string") return [];
		const full = resolve(cwd, path);
		const found = rules.filter((rule) => !shown.has(rule.file) && rule.globs.some((glob) => matchesGlob(relative(rule.root, full), glob)));
		for (const rule of found) shown.add(rule.file);
		return found;
	};

	pi.on("session_start", (_event, ctx) => start(ctx.cwd));
	pi.on("session_compact", () => shown.clear()); // the summary drops them

	pi.on("before_agent_start", (event) => {
		const always = rules.filter((rule) => rule.globs.length === 0);
		if (always.length) return { systemPrompt: `${event.systemPrompt}\n\n${show(always)}` };
	});

	pi.on("tool_call", (event, ctx) => {
		if (event.toolName !== "write" && event.toolName !== "edit") return;
		const found = fresh(ctx.cwd, (event.input as { path?: string }).path);
		if (found.length) return { block: true, reason: `Not done yet. These rules cover that file. Apply them and send the change again.\n${show(found)}` };
	});

	pi.on("tool_result", (event, ctx) => {
		if (event.toolName !== "read" || event.isError) return;
		const found = fresh(ctx.cwd, (event.input as { path?: string }).path);
		if (found.length) return { content: [...event.content, { type: "text", text: show(found) }] };
	});
}
