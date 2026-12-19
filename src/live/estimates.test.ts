import { expect, it } from "vitest";
import { TranscriptState } from "./transcript-state.js";
import { chatEstimate } from "./estimates.js";

const timestamp = "2026-02-01T10:00:00Z";
const day = Date.parse("2026-02-01T00:00:00Z");
function response(id: string, usage?: Record<string, unknown>, model = "claude-sonnet-4-6") {
  return {
    type: "assistant",
    requestId: id,
    timestamp,
    message: { model, usage, content: [{ type: "text", text: "12345678" }] },
  };
}

it("replaces character estimates with late partial or complete Claude usage, including zero", () => {
  const state = new TranscriptState();
  state.feed({ type: "user", message: { content: "123456789" }, timestamp });
  state.feed(response("a"));
  expect(state.estimator?.get(day)).toMatchObject({ input: 3, output: 2, tokensToday: 5, costUsd: 0.000039 });
  expect(state.estimator?.get(day + 86400000).tokensToday).toBe(0);
  state.feed(response("a", { input_tokens: 10 }));
  state.feed(response("a", { output_tokens: 0 }));
  state.feed(response("a", { input_tokens: 10, output_tokens: 0 }));
  expect(state.tokens).toMatchObject({ input: 10, output: 0 });
  expect(state.tokensSince(day)).toBe(10);
  expect(state.estimator?.get(day)).toMatchObject({ input: 0, output: 0, tokensToday: 0, costUsd: 0.00003 });
  state.feed({ type: "cost-state", totalCostUSD: 0 });
  expect(state.estimator?.get(day).costUsd).toBe(0);
  state.feed(response("b", { input_tokens: 1, output_tokens: 1 }));
  expect(state.estimator?.get(day).costUsd).toBeCloseTo(0.000018, 9);
});

it("prices each model separately, including cache hits, 5m and 1h writes without double charging thinking", () => {
  const state = new TranscriptState();
  state.feed(
    response(
      "a",
      {
        input_tokens: 100,
        output_tokens: 100,
        cache_read_input_tokens: 100,
        cache_creation: { ephemeral_5m_input_tokens: 100, ephemeral_1h_input_tokens: 100 },
        output_tokens_details: { thinking_tokens: 50 },
      },
      "claude-opus-4-5-20251101",
    ),
  );
  state.feed(response("b", { input_tokens: 100, output_tokens: 100 }, "claude-haiku-4-5"));
  expect(state.estimator?.get(day).costUsd).toBeCloseTo((100 * (5 + 25 + 0.5 + 6.25 + 10 + 1 + 5)) / 1e6, 9);
  expect(state.estimator?.get(day).models).toEqual(["claude-opus-4-5", "claude-haiku-4-5"]);
});

it("includes active time, measured inputs, fallback prompts and completed intervals beyond the rolling chart", () => {
  const row = {
    timedCount: 110,
    timedMs: 120000,
    measuredCount: 108,
    measuredInput: 2000,
    currentInput: 75,
    rateModel: "claude-opus-4-6",
    tokensPerSecond: 15,
    promptTokens: 25,
  };
  const estimate = chatEstimate(row, "claude", [2000], 10000);
  expect(estimate).toMatchObject({ input: 2125, output: 1950, tokensToday: 4075, basis: "duration" });
  expect(estimate.costUsd).toBeCloseTo((2125 * 5 + 1950 * 25) / 1e6, 9);
  expect(chatEstimate(row, "claude", [2000], null)).toMatchObject({ input: 2050, output: 1800 });
  expect(chatEstimate(row, "chatgpt", [], null).models).toEqual(["gpt-6.2-sol"]);
});
