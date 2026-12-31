export interface ToolRun {
  id: string;
  name: string;
  ok: boolean;
  ms: number;
}

export interface Summary {
  turns: number;
  /** Finished tool runs, in the order they started. */
  tools: ToolRun[];
  /** Ids of tool runs that started but never ended, in the order they started. */
  unfinished: string[];
  tokens: { input: number; output: number };
  /** The text parts of the last assistant message, joined. "" if there was none. */
  text: string;
  /** Numbers of the lines that couldn't be used, counted from 1. */
  badLines: number[];
}

/**
 * Sums up an agent's event log: UTF-8 JSON, one object per line, arriving in chunks cut anywhere, even inside a character.
 *
 * Lines end with "\n" or "\r\n", nothing else. The last one may have no ending. Blank lines are skipped, but counted.
 *
 * Events:
 *   { type: "tool_start", id: string, name: string, time: number }
 *   { type: "tool_end", id: string, isError: boolean, time: number }     time is in ms
 *   { type: "message_end", message: { role: string, content: Part[], usage?: { input: number, output: number } } }
 *     where a Part is { type: "text", text: string } or some other type, which is skipped.
 *     Usage counts for every message that has it. Text counts only for the role "assistant".
 *   { type: "turn_end" }
 * Other types are ignored. Tools can overlap, and an id can be used again once its run has ended.
 *
 * A bad line is one that isn't a JSON object with a string `type`, one of these events with a field missing or of
 * the wrong type, a tool_start whose id is still running, or a tool_end whose id isn't. It has no other effect.
 */
export async function summarize(chunks: AsyncIterable<Uint8Array>): Promise<Summary> {
  throw new Error("not written yet");
}
