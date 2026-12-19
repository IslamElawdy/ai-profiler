import type { LiveEstimate, LiveTokens } from "./protocol.js";
import type { AssistantRecord } from "../parse/types.js";

// Standard USD per million tokens, short contexts. Reference prices only.
// https://platform.claude.com/docs/en/about-claude/pricing
// https://developers.openai.com/api/docs/pricing
const rates = new Map<string, [number, number, number]>([
  ["gpt-5", [1.25, 10, 0.125]],
  ["gpt-5-mini", [0.25, 2, 0.025]],
  ["gpt-5-codex", [1.25, 10, 0.125]],
  ["gpt-5.1", [1.25, 10, 0.125]],
  ["gpt-5.1-codex", [1.25, 10, 0.125]],
  ["gpt-5.1-codex-max", [1.25, 10, 0.125]],
  ["gpt-5.1-codex-mini", [0.25, 2, 0.025]],
  ["gpt-5.2", [1.75, 14, 0.175]],
  ["gpt-5.2-codex", [1.75, 14, 0.175]],
  ["gpt-5.3-codex", [1.75, 14, 0.175]],
  ["gpt-5.4", [2.5, 15, 0.25]],
  ["gpt-5.4-mini", [0.75, 4.5, 0.075]],
  ["gpt-5.5", [5, 30, 0.5]],
  ["gpt-6.2-sol", [2, 10, 0.1]],
  ["gpt-6.3-astra", [8, 40, 0.4]],
  ["gpt-6.1-terra", [1, 5, 0.05]],
  ["gpt-6-luna", [0.1, 0.5, 0.01]],
  ["claude-sonnet-5-5", [2, 10, 0.1]],
  ["claude-sonnet-5", [2, 10, 0.2]],
  ["claude-sonnet-4-6", [3, 15, 0.3]],
  ["claude-sonnet-4-5", [3, 15, 0.3]],
  ["claude-sonnet-4", [3, 15, 0.3]],
  ["claude-haiku-4-5", [1, 5, 0.1]],
  ["claude-haiku-5-5", [0.1, 0.5, 0.01]],
  ["claude-opus-5-5", [4, 20, 0.2]],
  ["claude-opus-5", [5, 25, 0.5]],
  ["claude-opus-4-8", [5, 25, 0.5]],
  ["claude-opus-4-7", [5, 25, 0.5]],
  ["claude-opus-4-6", [5, 25, 0.5]],
  ["claude-opus-4-5", [5, 25, 0.5]],
  ["claude-opus-4-1", [15, 75, 1.5]],
  ["claude-opus-4", [15, 75, 1.5]],
  ["claude-fable-5-2", [8, 40, 0.2]],
  ["claude-fable-5-1", [10, 50, 0.25]],
  ["claude-fable-5", [10, 50, 1]],
]);

export function price(model: string, tokens: LiveTokens, hourWrites = 0): number {
  const [input, output, cached] =
    model === "claude-haiku-5-5" && tokens.input + tokens.cacheRead + tokens.cacheCreate > 100000
      ? ([0.5, 2.5, 0.05] as const)
      : rates.get(model)!;
  return (
    (tokens.input * input +
      tokens.output * output +
      tokens.cacheRead * cached +
      input * (tokens.cacheCreate * 1.25 + Math.min(tokens.cacheCreate, hourWrites) * 0.75)) /
    1e6
  );
}

function claudeRate(name: string | undefined): string {
  const id = name
    ?.toLowerCase()
    .replace(/\[.*\]$/, "")
    .replace(/-\d{8}$/, "")
    .replaceAll(".", "-");
  return id && rates.has(id) && id.startsWith("claude-") ? id : "claude-sonnet-4-6";
}

export function codexRate(model: string): string {
  const name = model.toLowerCase().replace(/-\d{4}-\d{2}-\d{2}$/, "");
  return name.startsWith("gpt-") && rates.has(name) ? name : "gpt-5.3-codex";
}

export function codexPrice(model: string, input: number, output: number, cached: number): number {
  const [base, generated, hit] = rates.get(model)!;
  const long =
    input + cached > 272000 && (model.startsWith("gpt-6") || model === "gpt-5.4" || model === "gpt-5.5");
  return ((input * base + cached * hit) * (long ? 2 : 1) + output * generated * (long ? 1.5 : 1)) / 1e6;
}

export function chars(content: unknown): number {
  if (typeof content === "string") return content.length;
  if (!Array.isArray(content)) return 0;
  let length = 0;
  for (const block of content) {
    if (block?.type === "text") length += chars(block.text);
    if (block?.type === "thinking") length += chars(block.thinking);
    if (block?.type === "tool_result") length += chars(block.content);
    if (block?.type === "tool_use") length += JSON.stringify(block.input ?? {}).length;
  }
  return length;
}

interface Request {
  inputChars: number;
  outputChars: number;
  at: number;
  model: string;
  input?: number;
  output?: number;
  cacheRead: number;
  cacheCreate: number;
  hourWrites: number;
}

// Keep numbers only. Late usage replaces provisional values for the same
// request, including usage repeated on multiple assistant content blocks.
export class ClaudeEstimator {
  private requests = new Map<string | number, Request>();
  private pending = 0;
  private sequence = 0;
  private checkpoint = 0;
  private revision = 0;
  private cached: { revision: number; day: number; estimate: LiveEstimate } | undefined;

  prompt(content: unknown) {
    this.pending += chars(content);
  }

  recordedCost() {
    this.checkpoint = this.requests.size;
    this.revision++;
  }

  assistant(record: AssistantRecord, at: number | undefined, model: string | undefined, tokens?: LiveTokens) {
    const msg = record.message;
    if (!msg || msg.model === "<synthetic>" || record.isApiErrorMessage) return;
    const id = record.requestId ?? msg.id ?? record.uuid ?? this.sequence++;
    const req: Request = this.requests.get(id) ?? {
      inputChars: this.pending,
      outputChars: 0,
      at: at ?? 0,
      model: claudeRate(model),
      cacheRead: 0,
      cacheCreate: 0,
      hourWrites: 0,
    };
    if (!this.requests.has(id)) this.pending = 0;
    req.outputChars += chars(msg.content);
    if (msg.model) req.model = claudeRate(msg.model);
    if (msg.usage && tokens) {
      if (msg.usage.input_tokens != null) req.input = Math.max(req.input ?? 0, tokens.input);
      if (msg.usage.output_tokens != null) req.output = Math.max(req.output ?? 0, tokens.output);
      if (msg.usage.cache_read_input_tokens != null)
        req.cacheRead = Math.max(req.cacheRead, tokens.cacheRead);
      if (msg.usage.cache_creation || msg.usage.cache_creation_input_tokens != null) {
        req.cacheCreate = Math.max(req.cacheCreate, tokens.cacheCreate);
        req.hourWrites = Math.max(req.hourWrites, msg.usage.cache_creation?.ephemeral_1h_input_tokens ?? 0);
      }
    }
    this.requests.set(id, req);
    this.revision++;
  }

  *entries() {
    let index = 0;
    for (const [id, req] of this.requests) {
      const missingInput = req.input == null ? Math.ceil(req.inputChars / 4) : 0;
      const missingOutput = req.output == null ? Math.ceil(req.outputChars / 4) : 0;
      const amount = price(
        req.model,
        {
          input: req.input ?? missingInput,
          output: req.output ?? missingOutput,
          cacheRead: req.cacheRead,
          cacheCreate: req.cacheCreate,
        },
        req.hourWrites,
      );
      yield {
        id,
        at: req.at,
        model: req.model,
        missingInput,
        missingOutput,
        covered: index++ < this.checkpoint,
        tokens: (req.input ?? missingInput) + (req.output ?? missingOutput) + req.cacheRead + req.cacheCreate,
        amount,
      };
    }
  }

  get(day: number): LiveEstimate {
    if (this.cached?.revision === this.revision && this.cached.day === day) return this.cached.estimate;
    let input = 0,
      output = 0,
      tokensToday = 0,
      cost = 0;
    const models = new Set<string>();
    for (const req of this.entries()) {
      input += req.missingInput;
      output += req.missingOutput;
      if (req.at >= day) tokensToday += req.missingInput + req.missingOutput;
      if (req.covered) continue;
      if (req.amount > 0) models.add(req.model);
      cost += req.amount;
    }
    const estimate: LiveEstimate = {
      input,
      output,
      tokensToday,
      costUsd: cost,
      models: [...models],
      basis: input + output > 0 ? "characters" : "usage",
    };
    this.cached = { revision: this.revision, day, estimate };
    return estimate;
  }
}

export function chatEstimate(
  row: Record<string, unknown>,
  provider: "chatgpt" | "claude",
  durations: number[],
  elapsed: number | null,
): LiveEstimate {
  const bounded = (value: unknown, fallback: number, max: number) =>
    typeof value === "number" && Number.isSafeInteger(value) && value >= 0 && value <= max ? value : fallback;
  const speed = bounded(row.tokensPerSecond, 25, 300) || 25;
  const defaultInput = bounded(row.promptTokens, 100, 100000);
  const model =
    typeof row.rateModel === "string" &&
    rates.has(row.rateModel) &&
    row.rateModel.startsWith(provider === "claude" ? "claude-" : "gpt-")
      ? row.rateModel
      : provider === "claude"
        ? "claude-sonnet-4-6"
        : "gpt-6.2-sol";
  const count = bounded(row.timedCount, durations.length, 100000);
  const ms = bounded(
    row.timedMs,
    durations.reduce((a, b) => a + b, 0),
    86400000,
  );
  const measuredCount = bounded(row.measuredCount, 0, count);
  const measuredInput = bounded(row.measuredInput, 0, 100000000);
  const input =
    measuredInput +
    (count - measuredCount) * defaultInput +
    (elapsed === null ? 0 : bounded(row.currentInput, defaultInput, 100000));
  const output = Math.round(((ms + (elapsed ?? 0)) * speed) / 1000);
  return {
    input,
    output,
    tokensToday: input + output,
    models: [model],
    basis: "duration",
    tokensPerSecond: speed,
    promptTokens: defaultInput,
    costUsd: price(model, { input, output, cacheCreate: 0, cacheRead: 0 }),
  };
}
