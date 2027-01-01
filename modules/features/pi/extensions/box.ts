/**
 * Runs pi's tools in the sandbox: bash, and every file that read, edit and write touch. `outside` leaves it, if you say yes.
 * settings.json turns pi's own tools off, so if this fails to load there are no tools at all.
 */
import { spawn } from "node:child_process";
import { access } from "node:fs/promises";
import {
	createBashToolDefinition,
	createEditToolDefinition,
	createReadToolDefinition,
	createWriteToolDefinition,
	type ExtensionAPI,
} from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const BOX = "@box@";

type Run = { input?: string; onData?: (data: Buffer) => void; signal?: AbortSignal; timeout?: number };

function box(cwd: string, args: string[], { input, onData, signal, timeout }: Run = {}) {
	return new Promise<{ code: number; out: Buffer; err: string }>((resolve, reject) => {
		if (signal?.aborted) return reject(new Error("aborted"));
		const child = spawn(BOX, args, { cwd, stdio: ["pipe", "pipe", "pipe"] });
		const out: Buffer[] = [];
		const err: Buffer[] = [];
		let late = false;
		const stop = () => child.kill("SIGTERM"); // box then stops everything inside; SIGKILL would leave it running
		const timer = timeout
			? setTimeout(() => {
					late = true;
					stop();
				}, timeout * 1000)
			: undefined;
		signal?.addEventListener("abort", stop, { once: true });
		child.stdin.on("error", () => {}); // the command may end without reading it
		child.stdin.end(input ?? "");
		child.stdout.on("data", onData ?? ((data) => out.push(data)));
		child.stderr.on("data", onData ?? ((data) => err.push(data)));
		child.on("error", reject);
		child.on("close", (code) => {
			clearTimeout(timer);
			signal?.removeEventListener("abort", stop);
			if (signal?.aborted) reject(new Error("aborted"));
			else if (late) reject(new Error(`timeout:${timeout}`)); // the form pi's bash tool expects
			else resolve({ code: code ?? 1, out: Buffer.concat(out), err: Buffer.concat(err).toString() });
		});
	});
}

/** Runs a small script on one path and returns what it prints. */
async function onFile(cwd: string, script: string, path: string, input?: string) {
	const { code, out, err } = await box(cwd, ["/bin/sh", "-c", script, "sh", path], { input });
	if (code !== 0) throw new Error(err.trim() || `exit code ${code}`);
	return out;
}

/** Shows what could hide in a line: control characters and the ones that reorder text. */
function visible(line: string) {
	return line.replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, (c) => `\\u{${c.codePointAt(0)?.toString(16)}}`);
}

/** The command with a bar before every row, so that no part of it can pass for the text around it. */
function framed(command: string) {
	const width = Math.max(20, (process.stdout.columns ?? 80) - 8);
	const rows = command.split("\n").flatMap((line) => visible(line).match(new RegExp(`.{1,${width}}`, "gu")) ?? [""]);
	return rows.map((row) => `│ ${row}`).join("\n");
}

export default function (pi: ExtensionAPI) {
	const files = (cwd: string) => ({
		access: (path: string) => access(path), // ENOENT makes pi try other spellings; the box decides about the rest
		readFile: (path: string) => onFile(cwd, 'cat -- "$1"', path),
		writeFile: async (path: string, content: string) => void (await onFile(cwd, 'cat > "$1"', path, content)),
		mkdir: async (path: string) => void (await onFile(cwd, 'mkdir -p -- "$1"', path)),
		detectImageMimeType: async (path: string) => {
			const type = (await onFile(cwd, '/usr/bin/file --brief --mime-type -- "$1"', path)).toString().trim();
			return ["image/jpeg", "image/png", "image/gif", "image/webp"].includes(type) ? type : null;
		},
	});
	const bash = {
		exec: async (command: string, cwd: string, run: Run) => {
			// For repos whose tests make git repos. Comes from you or from `devenv.nix`, which nothing in the box can write
			const git = process.env.BOX_SCRATCH_GIT ? ["--scratch-git"] : [];
			const { code } = await box(cwd, [...git, "/bin/bash", "-c", command], run);
			return { exitCode: code };
		},
	};

	const make = {
		read: (cwd: string) => createReadToolDefinition(cwd, { operations: files(cwd) }),
		edit: (cwd: string) => createEditToolDefinition(cwd, { operations: files(cwd) }),
		write: (cwd: string) => createWriteToolDefinition(cwd, { operations: files(cwd) }),
		bash: (cwd: string) => createBashToolDefinition(cwd, { operations: bash }),
	};
	for (const tool of Object.values(make)) {
		pi.registerTool({
			...tool(process.cwd()),
			execute: (id: string, params: any, signal: any, onUpdate: any, ctx: any) =>
				(tool(ctx.cwd) as any).execute(id, params, signal, onUpdate, ctx),
		} as any);
	}

	pi.registerTool({
		name: "outside",
		label: "outside",
		description:
			"Run one bash command outside the sandbox. The user sees the command and your reason and has to approve it. Never use it for something bash can do.",
		promptSnippet: "Run one bash command outside the sandbox, if the user approves",
		promptGuidelines: [
			"bash, read, edit and write run in a sandbox: only this repo and the temp folder, no internet, no git commits, no .env files or other secrets, no changes to what git, direnv and agents load by themselves. `Operation not permitted` usually means the sandbox.",
			"When a step needs more, such as a git commit, nix, a download or a simulator, use outside with one short command and say why. If the user refuses, do not look for another way to do the same.",
		],
		parameters: Type.Object({
			command: Type.String({ description: "One short bash command" }),
			reason: Type.String({ description: "Why it cannot run in the sandbox, in one sentence" }),
			timeout: Type.Optional(Type.Number({ description: "Timeout in seconds" })),
		}),
		executionMode: "sequential",
		async execute(id, { command, reason, timeout }, signal, onUpdate, ctx) {
			if (!ctx.hasUI) throw new Error("Nobody is here to approve this. Stop, and say which command you need and why.");
			if (command.length > 1000 || command.split("\n").length > 15)
				throw new Error("Too long to check at a glance. Ask for one short step.");
			const why = visible(reason.slice(0, 300).replace(/\s+/g, " "));
			const question = `Run this outside the sandbox?\n\n${framed(command)}\n\nIn ${visible(ctx.cwd)}\nWhy: ${why}`;
			// No comes first: enter picks it, also when the question opens while you type
			if ((await ctx.ui.select(question, ["No", "Yes, run it"], { signal })) !== "Yes, run it")
				throw new Error("The user said no. Do not look for another way to do the same. Go on without it, or stop and explain.");
			return createBashToolDefinition(ctx.cwd).execute(id, { command, timeout }, signal, onUpdate as any, ctx);
		},
	});

	// pi's other built-in tools would run outside the sandbox
	pi.on("tool_call", (event) => {
		if (["grep", "find", "ls", "powershell"].includes(event.toolName))
			return { block: true, reason: `Use bash instead of ${event.toolName}: it runs in the sandbox.` };
	});
}
