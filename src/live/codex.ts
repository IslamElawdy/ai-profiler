import { CodexStream, object } from "../parse/imports.js";
import type { TranscriptRecord, Usage } from "../parse/types.js";
import type { LiveEstimate } from "./protocol.js";
import { chars, codexPrice, codexRate } from "./estimates.js";

// One window between usage events. Keep only lengths, never prompt or tool text.
// event_msg may mirror response_item, or be the only source in older logs.
function windowCounts() {
  return { input: 0, output: 0, userEvent: 0, assistantEvent: 0, toolsIn: 0, toolsOut: 0, at: 0 };
}

export type CodexUsage = [at: number, tokens: number, cost: number, estimated: boolean, responseId?: unknown];

export class CodexLive {
  private stream = new CodexStream();
  private pending = windowCounts();
  private missingByDay = new Map<number, number>();
  private input = 0;
  private output = 0;
  private cost = 0;
  private models = new Set<string>();

  constructor(private readonly onUsage?: (...usage: CodexUsage) => void) {}

  finish() {
    this.commit();
  }

  get busy() {
    return this.stream.busy;
  }
  get model() {
    return this.stream.model;
  }

  feed(row: Record<string, unknown>): TranscriptRecord[] {
    const payload = object(row.payload);
    if (row.type === "event_msg") {
      if (payload.type === "task_started" || payload.type === "turn_started") this.commit();
      if (payload.type === "user_message") this.pending.userEvent += chars(payload.message);
      if (payload.type === "agent_message") this.pending.assistantEvent += chars(payload.message);
    }
    const decoded = this.stream.feed(row);
    for (const record of decoded) {
      if (record.type === "assistant" && record.message?.usage) {
        this.commit(record.message.usage, Date.parse(record.timestamp ?? ""), payload.response_id);
      } else if (record.type === "assistant") {
        const content = record.message?.content;
        if (payload.type === "message") this.pending.output += chars(content);
        else this.pending.toolsOut += chars(content);
      } else if (record.type === "user") {
        const content = record.message?.content;
        if (payload.type === "message") this.pending.input += chars(content);
        else this.pending.toolsIn += chars(content);
      }
    }
    if (
      !this.pending.at &&
      (this.pending.input ||
        this.pending.output ||
        this.pending.userEvent ||
        this.pending.assistantEvent ||
        this.pending.toolsIn ||
        this.pending.toolsOut)
    ) {
      this.pending.at = typeof row.timestamp === "string" ? Date.parse(row.timestamp) || 0 : 0;
    }
    return decoded;
  }

  private calculate(usage?: Usage) {
    const p = this.pending;
    const input = usage?.input_tokens == null ? Math.ceil(((p.input || p.userEvent) + p.toolsIn) / 4) : 0;
    const output =
      usage?.output_tokens == null ? Math.ceil(((p.output || p.assistantEvent) + p.toolsOut) / 4) : 0;
    const model = codexRate(this.model);
    const cost = codexPrice(
      model,
      usage?.input_tokens ?? input,
      usage?.output_tokens ?? output,
      usage?.cache_read_input_tokens ?? 0,
    );
    return { input, output, model, cost };
  }

  private commit(usage?: Usage, at?: number, responseId?: unknown) {
    const { input, output, model, cost } = this.calculate(usage);
    const total =
      input +
      output +
      (usage?.input_tokens ?? 0) +
      (usage?.output_tokens ?? 0) +
      (usage?.cache_read_input_tokens ?? 0);
    if (total) this.onUsage?.(at || this.pending.at, total, cost, input + output > 0, responseId);
    this.input += input;
    this.output += output;
    if (input + output) {
      const day = new Date(this.pending.at).setHours(0, 0, 0, 0);
      this.missingByDay.set(day, (this.missingByDay.get(day) ?? 0) + input + output);
    }
    this.cost += cost;
    if (cost) this.models.add(model);
    this.pending = windowCounts();
  }

  get(day: number): LiveEstimate {
    const pending = this.calculate();
    const input = this.input + pending.input;
    const output = this.output + pending.output;
    const models = new Set(this.models);
    if (pending.cost) models.add(pending.model);
    return {
      input,
      output,
      tokensToday:
        (this.missingByDay.get(day) ?? 0) + (this.pending.at >= day ? pending.input + pending.output : 0),
      models: [...models],
      costUsd: this.cost + pending.cost,
      basis: input || output ? "characters" : "usage",
    };
  }
}
