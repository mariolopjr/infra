/** Commits without opening the sandbox: fixed git commands, no free arguments, no hooks. Everything else that runs in it cannot write to `.git`. */
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const GIT = "@git@";

export default function (pi: ExtensionAPI) {
	const git = (cwd: string, ...args: string[]) => {
		const env = { ...process.env, GIT_SEQUENCE_EDITOR: "true", GIT_EDITOR: "true" };
		const run = spawnSync(GIT, ["-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-c", "advice.mergeConflict=false", ...args], { cwd, encoding: "utf8", env });
		if (run.status !== 0) throw new Error(`git ${args[0]}: ${(run.stderr || run.stdout).trim()}`);
		return run.stdout.trim();
	};
	const replaying = (cwd: string) => existsSync(resolve(cwd, git(cwd, "rev-parse", "--git-path", "rebase-merge")));
	const conflicts = (cwd: string) => git(cwd, "diff", "--name-only", "-z", "--relative", "--diff-filter=U").split("\0").filter(Boolean);
	// Back to before `into`: the changes are in the working tree, not committed
	const back = (cwd: string) => {
		if (replaying(cwd)) git(cwd, "rebase", "--abort");
		git(cwd, "reset", "-q", "--soft", "HEAD~1");
	};
	const replay = (cwd: string, ...args: string[]) => {
		try {
			git(cwd, "rebase", ...args);
		} catch (error) {
			const files = replaying(cwd) ? conflicts(cwd) : [];
			if (files.length)
				throw new Error(
					`Conflict in ${files.join(", ")} while "${git(cwd, "log", "-1", "--format=%s", "REBASE_HEAD")}" is replayed. Write in these files what is right at that commit, without the markers, then call \`commit\` with \`resolved: true\`. \`resolved: false\` goes back to before.`,
				);
			back(cwd);
			throw error;
		}
	};
	const said = (text: string) => ({ content: [{ type: "text" as const, text }], details: {} });

	pi.registerTool({
		name: "commit",
		label: "commit",
		description:
			"Commit everything that changed in the working tree. With `message`: a new commit. With `into`: the changes become part of that earlier commit of this branch, and the ones after it are replayed. When that stops at a conflict: with `resolved`.",
		parameters: Type.Object({
			message: Type.Optional(Type.String({ description: "Subject, then an empty line and the body" })),
			into: Type.Optional(Type.String({ description: "Hash of the commit these changes belong to" })),
			branch: Type.Optional(Type.String({ description: "Make this new branch first. Needed on main" })),
			resolved: Type.Optional(Type.Boolean({ description: "Only after a conflict. true: it is solved in the files, go on. false: back to before `into`" })),
		}),
		async execute(_id, { message, into, branch, resolved }, _signal, _update, ctx) {
			const log = () => said(git(ctx.cwd, "log", "--oneline", "--stat=100", "main..HEAD"));
			if (replaying(ctx.cwd)) {
				if (resolved === undefined) throw new Error("a conflict is open. Solve it and call this with `resolved: true`, or go back with `resolved: false`");
				if (!resolved) {
					back(ctx.cwd);
					return said("The changes are in the working tree again, not committed");
				}
				const open = conflicts(ctx.cwd).filter((file) => existsSync(join(ctx.cwd, file)) && /^<{7} HEAD$/m.test(readFileSync(join(ctx.cwd, file), "utf8")));
				if (open.length) throw new Error(`there are still markers in ${open.join(", ")}`);
				git(ctx.cwd, "add", "-A");
				replay(ctx.cwd, "--continue");
				return log();
			}
			if (resolved !== undefined) throw new Error("no conflict is open");
			if (!message === !into) throw new Error("either `message` or `into`");
			if (into && !/^[0-9a-f]{6,64}$/.test(into)) throw new Error("`into` is a commit hash");
			if (branch) git(ctx.cwd, "switch", "-q", "-c", git(ctx.cwd, "check-ref-format", "--branch", branch));
			if (git(ctx.cwd, "branch", "--show-current") === "main") throw new Error("this is main. Nothing is committed on it directly: name a new `branch`");
			if (into && !git(ctx.cwd, "rev-list", "main..HEAD").split("\n").some((commit) => commit.startsWith(into)))
				throw new Error(`${into} is not a commit of this branch, or it is on main already. Make it a new commit`);
			git(ctx.cwd, "add", "-A");
			if (into) {
				git(ctx.cwd, "commit", "-q", `--fixup=${into}`);
				replay(ctx.cwd, "-q", "-i", "--autosquash", "main");
			} else git(ctx.cwd, "commit", "-q", `--message=${message}`);
			return log();
		},
	});

	pi.registerTool({
		name: "land",
		label: "land",
		description: "Fast-forward main to the last commit of this branch. The branch goes on from there.",
		parameters: Type.Object({}),
		async execute(_id, _args, _signal, _update, ctx) {
			if (git(ctx.cwd, "status", "--porcelain")) throw new Error("there are changes that are not committed");
			git(ctx.cwd, "fetch", "-q", ".", "HEAD:main");
			return said(`main is at ${git(ctx.cwd, "log", "-1", "--format=%h %s", "main")}`);
		},
	});
}
