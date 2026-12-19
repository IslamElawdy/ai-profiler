import { readFile } from "node:fs/promises";
import type { ContentBlock, ParseResult, TranscriptRecord, Usage } from "./types.js";

type Row = Record<string, unknown>;
export function object(value: unknown): Row {
  return value && typeof value === "object" && !Array.isArray(value) ? (value as Row) : {};
}
function str(value: unknown): string {
  return typeof value === "string" ? value : "";
}
function list(value: unknown): unknown[] {
  return Array.isArray(value) ? value : [];
}
function timestamp(value: unknown): string | undefined {
  const ms = typeof value === "number" ? value * (value < 1e11 ? 1000 : 1) : Date.parse(str(value));
  return Number.isFinite(new Date(ms).getTime()) ? new Date(ms).toISOString() : undefined;
}
function count(value: unknown): number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0 ? value : 0;
}

// OpenAI includes cached input in input_tokens and reasoning in output_tokens.
function usage(row: Row): Usage {
  const input = count(row.input_tokens ?? row.prompt_tokens);
  const cached = Math.min(
    input,
    count(
      row.cached_input_tokens ?? object(row.input_tokens_details ?? row.prompt_tokens_details).cached_tokens,
    ),
  );
  return {
    input_tokens: input - cached,
    cache_read_input_tokens: cached,
    output_tokens: count(row.output_tokens ?? row.completion_tokens),
    output_tokens_details: {
      thinking_tokens: count(
        row.reasoning_output_tokens ??
          object(row.output_tokens_details ?? row.completion_tokens_details).reasoning_tokens,
      ),
    },
  };
}

function tool(call: Row): ContentBlock {
  const fn = call.function ? object(call.function) : call;
  let input = fn.arguments ?? fn.input;
  if (typeof input === "string") {
    try {
      input = JSON.parse(input);
    } catch {
      /* custom tools can take plain text */
    }
  }
  return { type: "tool_use", id: str(call.call_id ?? call.id), name: str(fn.name), input };
}

export function message(row: Row, defaultModel = ""): TranscriptRecord | undefined {
  const at = timestamp(row.timestamp ?? row.create_time ?? row.created_at);
  const base = at ? { timestamp: at } : {};
  const content = row.content;
  const text =
    typeof content === "string"
      ? content
      : list(object(content).parts ?? content)
          .map((p) => str(p) || str(object(p).text))
          .filter(Boolean)
          .join("\n");
  switch (row.role) {
    case "user":
      return { ...base, type: "user", message: { content: text } };
    case "tool":
      return {
        ...base,
        type: "user",
        message: {
          content: [
            {
              type: "tool_result",
              tool_use_id: str(row.tool_call_id),
              content: text,
              is_error: row.is_error === true,
            },
          ],
        },
      };
    case "assistant": {
      const blocks: ContentBlock[] = text ? [{ type: "text", text }] : [];
      for (const call of list(row.tool_calls)) blocks.push(tool(object(call)));
      const model = str(row.model) || defaultModel;
      return {
        ...base,
        type: "assistant",
        message: {
          content: blocks,
          ...(model && { model }),
          ...(row.usage ? { usage: usage(object(row.usage)) } : {}),
        },
      };
    }
  }
}

// Walk backwards from the selected leaf. Siblings are alternative replies or edits.
function branch(chat: Row): Row[] {
  const mapping = object(chat.mapping);
  const seen = new Set<string>();
  const rows: Row[] = [];
  let id = str(chat.current_node);
  if (!id) throw new Error("ChatGPT conversation has no current_node");
  while (id) {
    if (seen.has(id) || !Object.hasOwn(mapping, id)) throw new Error("Invalid ChatGPT conversation branch");
    seen.add(id);
    const node = object(mapping[id]);
    const msg = object(node.message);
    const meta = object(msg.metadata);
    if (!meta.is_visually_hidden_from_conversation) {
      rows.push({
        ...msg,
        role: object(msg.author).role,
        model: meta.model_slug,
        usage: meta.usage ?? msg.usage,
      });
    }
    id = str(node.parent);
  }
  return rows.reverse();
}

export async function importJson(path: string, query?: string): Promise<ParseResult> {
  const data: unknown = JSON.parse(await readFile(path, "utf8"));
  const chats =
    Array.isArray(data) && data.some((v) => object(v).mapping)
      ? data.map(object)
      : [Array.isArray(data) ? ({ messages: data } as Row) : object(data)];
  const id = (chat: Row) => str(chat.conversation_id ?? chat.id);
  const matches = query ? chats.filter((c) => id(c).startsWith(query) || str(c.title) === query) : chats;
  if (matches.length !== 1) {
    const choices = matches
      .slice(0, 10)
      .map((c) => [id(c), str(c.title)].join("  "))
      .join("\n");
    throw new Error(
      `${matches.length} conversations matched. Select one with --conversation <id-prefix or exact title>.\n${choices}`,
    );
  }
  const chat = matches[0]!;
  const rows = chat.mapping ? branch(chat) : list(chat.messages).map(object);
  const records: TranscriptRecord[] = [];
  if (str(chat.title)) records.push({ type: "custom-title", customTitle: str(chat.title) });
  for (const row of rows) {
    const record = message(row, str(chat.model));
    if (record) records.push(record);
  }
  const sessionId = id(chat);
  return {
    provider: chat.mapping ? "chatgpt" : "generic",
    records,
    ...(/^[a-zA-Z0-9_-]{1,128}$/.test(sessionId) ? { sessionId } : {}),
    diagnostics: { skippedLines: 0, unknownRecordTypes: {} },
  };
}

/** Decode the canonical response stream, ignoring mirrored event_msg text. */
export class CodexStream {
  model = "";
  private cwd = "";
  private total: number | undefined;
  private cumulative: Row = {};
  private responseIds = new Set<string>();
  private pendingMirror: string | undefined;
  private titled = false;
  busy = false;

  feed(row: Row): TranscriptRecord[] {
    const p = object(row.payload);
    const at = timestamp(row.timestamp);
    if (str(p.cwd)) this.cwd = str(p.cwd);
    const base = { ...(at && { timestamp: at }), ...(this.cwd && { cwd: this.cwd }) };
    if (row.type === "turn_context" || row.type === "session_meta") this.model = str(p.model) || this.model;
    if (row.type === "event_msg") {
      if (p.type === "task_started" || p.type === "turn_started") this.busy = true;
      if (p.type === "task_complete" || p.type === "turn_complete" || p.type === "turn_aborted")
        this.busy = false;
    }
    const direct = row.type === "token_usage_record";
    if (direct || (row.type === "event_msg" && p.type === "token_count")) {
      const info = object(p.info);
      const totals = object(direct ? p.thread_token_usage : info.total_token_usage);
      const total = totals.total_tokens;
      const responseId = str(p.response_id);
      if (responseId && this.responseIds.has(responseId)) return [];
      let raw = object(direct ? p.usage : info.last_token_usage);
      // Older logs sometimes have cumulative counts only. Convert those
      // snapshots to increments before handing them to the shared pipeline.
      if (
        raw.input_tokens == null &&
        raw.output_tokens == null &&
        typeof totals.input_tokens === "number" &&
        typeof totals.output_tokens === "number"
      ) {
        raw = {};
        for (const key of [
          "input_tokens",
          "cached_input_tokens",
          "output_tokens",
          "reasoning_output_tokens",
        ]) {
          const current = count(totals[key]);
          const previous = count(this.cumulative[key]);
          raw[key] = current >= previous ? current - previous : current;
        }
      }
      if (raw.input_tokens == null && raw.output_tokens == null) return [];
      const signature = JSON.stringify([raw.input_tokens, raw.cached_input_tokens ?? 0, raw.output_tokens]);
      // Newer rollouts emit both records for one response. Thread and
      // session counters can differ, so also match the mirrored usage itself.
      const mirrored = !direct && this.pendingMirror === signature;
      this.pendingMirror = direct ? signature : undefined;
      const repeated = typeof total === "number" && total === this.total;
      if (typeof total === "number") this.total = total;
      if (typeof totals.input_tokens === "number") this.cumulative = totals;
      if (mirrored || (repeated && !responseId)) return [];
      if (responseId) this.responseIds.add(responseId);
      this.model = str(p.model) || this.model;
      const reported = usage(raw);
      if (raw.input_tokens == null) delete reported.input_tokens;
      if (raw.output_tokens == null) delete reported.output_tokens;
      return [{ ...base, type: "assistant", message: { model: this.model, usage: reported } }];
    }
    if (row.type !== "response_item") return [];
    if (p.type === "message") {
      const msg = message({ ...p, timestamp: at }, this.model);
      if (!msg) return [];
      if (msg.type === "user") {
        const text = str(msg.message?.content);
        if (
          !text ||
          /^(?:<environment_context>|<permissions instructions>|# AGENTS\.md instructions)/.test(text.trim())
        )
          return [];
        if (!this.titled) {
          this.titled = true;
          return [
            { type: "ai-title", aiTitle: text.replace(/\s+/g, " ").slice(0, 120) },
            { ...base, ...msg },
          ];
        }
      }
      return [{ ...base, ...msg }];
    }
    if (p.type === "function_call_output" || p.type === "custom_tool_call_output") {
      return [
        {
          ...base,
          type: "user",
          message: { content: [{ type: "tool_result", tool_use_id: str(p.call_id), content: p.output }] },
        },
      ];
    }
    if (p.type !== "function_call" && p.type !== "custom_tool_call" && p.type !== "reasoning") return [];
    const block: ContentBlock = p.type === "reasoning" ? { type: "thinking" } : tool(p);
    return [{ ...base, type: "assistant", message: { model: this.model, content: [block] } }];
  }
}

// Usage arrives after a response. Attach it without adding a fake reply to the timeline.
export function appendCodex(records: TranscriptRecord[], decoded: TranscriptRecord[]): void {
  for (const record of decoded) {
    if (record.type === "assistant" && record.message?.usage) {
      let i = records.length - 1;
      while (i >= 0 && records[i]?.type !== "assistant") i--;
      const last = records[i];
      if (last?.type === "assistant" && last.message && !last.message.usage) {
        last.message.usage = record.message.usage;
        continue;
      }
    }
    records.push(record);
  }
}
