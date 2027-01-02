/** An agent that replies `STUCK` ends with an error, so that the chain it runs in stops there and the reply reaches whoever called it. */
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI) {
	pi.on("agent_end", ({ messages }, ctx) => {
		if (ctx.hasUI) return;
		const last = messages.findLast((message) => message.role === "assistant");
		const text = last?.content.find((part) => part.type === "text")?.text;
		process.exitCode = text?.trimStart().startsWith("STUCK") ? 1 : 0;
	});
}
