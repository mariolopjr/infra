// The slice of @earendil-works/pi-coding-agent used here.
declare module "@earendil-works/pi-coding-agent" {
  export interface ExtensionContext {
    cwd: string;
    /** False in print and JSON mode: dialogs can't be shown. */
    hasUI: boolean;
    ui: {
      confirm(title: string, message: string): Promise<boolean>;
      notify(message: string, type?: "info" | "warning" | "error"): void;
    };
  }
  export interface ToolCallEvent {
    type: "tool_call";
    toolCallId: string;
    /** "bash" has input.command, "write" and "edit" have input.path. */
    toolName: string;
    input: Record<string, unknown>;
  }
  export interface ToolCallEventResult {
    /** Block the tool from running. The model sees `reason`. */
    block?: boolean;
    reason?: string;
  }
  export interface ExtensionAPI {
    on(event: "session_start", handler: (event: { type: "session_start" }, ctx: ExtensionContext) => void | Promise<void>): void;
    on(
      event: "tool_call",
      handler: (event: ToolCallEvent, ctx: ExtensionContext) => ToolCallEventResult | void | Promise<ToolCallEventResult | void>,
    ): void;
    registerCommand(name: string, options: { description?: string; handler: (args: string, ctx: ExtensionContext) => Promise<void> }): void;
  }
}

declare module "node:os" {
  export function homedir(): string;
}
declare module "node:path" {
  export function resolve(...paths: string[]): string;
  export function relative(from: string, to: string): string;
  export function isAbsolute(path: string): boolean;
  export function join(...paths: string[]): string;
  export function basename(path: string): string;
  export const sep: string;
}
