/** Tells pi which Rex pane it runs in, as Rex's own hook does for Claude Code. Pi has no command hooks. */
import { execFile } from "node:child_process";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI) {
	let context: Promise<string> | undefined;

	pi.on("session_start", (_event, ctx) => {
		// Without a user nobody can approve a rex command
		if (!process.env.REX_BLOCK || !ctx.hasUI) return;
		context = new Promise((resolve) => {
			const args = ["__internal", "session-start", "--agent", "pi", "--feature-session-naming=false"];
			execFile("@rex@", args, { timeout: 5000 }, (_error, stdout) => resolve(stdout.trim())).stdin?.end();
		});
	});

	pi.on("before_agent_start", async (event) => {
		const text = await context;
		if (text) event.systemPromptOptions.sections.rex = `${text}\n\nRun every rex command with the outside tool. In bash, rex can't reach Rex and REX_BLOCK is not set.`;
	});
}
