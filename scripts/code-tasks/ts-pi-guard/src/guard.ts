/**
 * Guard: keeps the agent's file tools inside the project, and asks before risky commands.
 *
 * write and edit
 *   - Blocked when the path is outside ctx.cwd. Paths can be relative to cwd, absolute, or start with "~/".
 *     Reason: `<path> is outside the project`, with the path as the model gave it.
 *   - Blocked when any part of the path below cwd is ".git" or "node_modules", or the file name is ".env" or starts
 *     with ".env.". Reason: `<path> is protected`. Outside wins when both apply.
 *   - Blocked when there is no path string. Reason: `missing path`.
 *
 * bash is risky when any of its commands is one of these. Commands are separated by ; & | or a newline (&& and || too),
 * and words by spaces or tabs. Quotes need no special care.
 *   - sudo, whatever follows
 *   - rm with both a recursive (-r, -R, --recursive) and a force (-f, --force) flag, also joined like -rf or -vfR
 *   - git push with --force, -f or --force-with-lease (also --force-with-lease=<ref>)
 *   Leading variable assignments (A=1 rm -rf x) don't hide a command. A path to the program (/bin/rm) doesn't either.
 *   - With a UI, asks with confirm("Run this?", <the whole command>). A yes is remembered: the exact same command isn't
 *     asked about again until the next session_start. A no blocks with the reason `refused by the user`, and is not remembered.
 *   - Without a UI it is blocked. Reason: `needs approval: <the whole command>`.
 *   - Calls can overlap: the same command asked twice at once shows one dialog, and both get its answer.
 *
 * /guard off and /guard on switch all of this; /guard with nothing or "status" only reports. Each answers with
 * notify("guard is on", "info") or notify("guard is off", "info"). Anything else: notify("usage: /guard [on|off|status]", "error").
 * A session_start switches it back on.
 */
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function guard(pi: ExtensionAPI): void {}
