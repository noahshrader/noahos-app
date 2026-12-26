import type { Sql } from "./sql.js";
import type { CloudSettings } from "./settings.js";
import { Toolbox, summary, toolJSON, toolsFor, type Principal } from "./tools.js";
import { prettyText } from "./text.js";

type Json = unknown;
const SUPPORTED = ["2025-11-25", "2025-06-18", "2025-03-26"];

export type RpcReply = { kind: "json"; body: unknown } | { kind: "accepted" };

/** MCP over JSON-RPC, as `MCPServer` has it: no session, every request stands alone, one request at a time. */
export class RpcServer {
  constructor(
    private sql: Sql,
    private settings: CloudSettings,
    private version = "cloud-1",
    private now: () => Date = () => new Date(),
    private log: (tool: string, isError: boolean, client?: string, bytes?: number) => void = () => {},
  ) {}

  async handle(rawBody: string, principal: Principal): Promise<RpcReply> {
    let message: unknown;
    try { message = JSON.parse(rawBody); } catch { return this.error(null, -32700, "The request is not JSON."); }
    if (message === null || typeof message !== "object" || Array.isArray(message)) return this.error(null, -32600, "Send one request at a time.");
    const m = message as Record<string, Json>;
    const id = m.id;
    if (typeof m.method !== "string") {
      return id === undefined || m.result !== undefined || m.error !== undefined ? { kind: "accepted" } : this.error(id ?? null, -32600, "The request has no method.");
    }
    if (id === undefined) return { kind: "accepted" }; // a notification
    const params = (m.params && typeof m.params === "object" ? m.params : {}) as Record<string, Json>;
    const toolbox = new Toolbox(this.sql, this.settings, this.now);

    switch (m.method) {
      case "initialize": {
        const asked = typeof params.protocolVersion === "string" ? params.protocolVersion : "";
        const version = SUPPORTED.includes(asked) ? asked : SUPPORTED[0];
        this.log("initialize", false, principal.client);
        return this.reply(id, {
          protocolVersion: version,
          capabilities: { tools: { listChanged: false }, prompts: { listChanged: false } },
          serverInfo: { name: "noahos", title: "NoahOS", version: this.version },
          instructions: summary(await toolbox.general()),
        });
      }
      case "ping": return this.reply(id, {});
      case "tools/list": {
        const tools = toolsFor(principal.scope);
        this.log("tools/list", false, principal.client);
        return this.reply(id, { tools: tools.map(toolJSON) });
      }
      case "tools/call": {
        const name = typeof params.name === "string" ? params.name : undefined;
        if (!name) return this.reply(id, toolAnswer({ error: "The request names no tool." }, true));
        const args = (params.arguments && typeof params.arguments === "object" ? params.arguments : {}) as Record<string, Json>;
        const result = await toolbox.call(name, args, principal);
        const answer = toolAnswer(result.value, result.isError);
        this.log(name, result.isError, principal.client, Buffer.byteLength(answer.content[0]!.text));
        return this.reply(id, answer);
      }
      case "prompts/list":
        return this.reply(id, { prompts: [{
          name: "noahos_instructions", title: "NoahOS instructions", description: "How to work with NoahOS, in general or for one workflow.",
          arguments: [{ name: "topic", description: "A workflow, such as “Goals review”. Leave out for the general instructions.", required: false }],
        }] });
      case "prompts/get": {
        let text = await toolbox.general();
        const args = (params.arguments && typeof params.arguments === "object" ? params.arguments : {}) as Record<string, Json>;
        const topic = typeof args.topic === "string" ? args.topic : "";
        if (topic) {
          const found = await toolbox.topic(topic);
          if (found) text += "\n\n---\n\n" + found.text;
        }
        return this.reply(id, { description: "How to work with NoahOS", messages: [{ role: "user", content: { type: "text", text } }] });
      }
      case "resources/list": return this.reply(id, { resources: [] });
      case "resources/templates/list": return this.reply(id, { resourceTemplates: [] });
      default: return this.error(id, -32601, `“${m.method}” is not supported.`);
    }
  }

  private reply(id: Json, result: unknown): RpcReply {
    return { kind: "json", body: { jsonrpc: "2.0", id, result } };
  }

  private error(id: Json, code: number, message: string): RpcReply {
    return { kind: "json", body: { jsonrpc: "2.0", id, error: { code, message } } };
  }
}

/** A tool's answer as MCP has it: text for the model to read (JSON, indented), flagged when it is an error. */
function toolAnswer(value: Record<string, unknown>, isError: boolean) {
  return { content: [{ type: "text", text: prettyText(value) }], isError };
}
