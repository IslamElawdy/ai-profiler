import { expect, it } from "vitest";
import { CodexLive } from "./codex.js";
import { TranscriptState } from "./transcript-state.js";
import { codexPrice } from "./estimates.js";

it("keeps unreported Codex turns separate and resets daily estimates", () => {
  const stream = new CodexLive();
  const day = new Date(2026, 9, 5).getTime();
  const feed = (timestamp: number, type: string, message = "") =>
    stream.feed({
      type: "event_msg",
      timestamp: new Date(timestamp).toISOString(),
      payload: { type, message },
    });
  feed(day - 4000, "task_started");
  feed(day - 3000, "user_message", "hello");
  feed(day - 2000, "agent_message", "done");
  feed(day - 1000, "task_complete");
  feed(day, "task_started");
  feed(day + 100, "user_message", "next");
  expect(stream.get(day)).toMatchObject({ input: 3, output: 1, tokensToday: 1, models: ["gpt-5.3-codex"] });
  stream.feed({ type: "token_usage_record", payload: { usage: { input_tokens: 20, output_tokens: 30 } } });
  expect(stream.get(day)).toMatchObject({ input: 2, output: 1, tokensToday: 0 });
});

it("uses cumulative-only Codex counters once, splitting cached input from normal input", () => {
  const stream = new CodexLive();
  const state = new TranscriptState(false);
  for (const n of [1, 1, 2]) {
    const total_token_usage = {
      input_tokens: 50 * n,
      cached_input_tokens: 20 * n,
      output_tokens: 10 * n,
      total_tokens: 60 * n,
    };
    for (const row of stream.feed({
      type: "event_msg",
      payload: { type: "token_count", info: { total_token_usage } },
    }))
      state.feed({ ...row });
  }
  expect(state.tokens).toMatchObject({ input: 60, cacheRead: 40, output: 20 });
  expect(stream.get(0).costUsd).toBeCloseTo((60 * 1.75 + 40 * 0.175 + 20 * 14) / 1e6, 12);
});

it("applies long context pricing only above the threshold, including cached tokens", () => {
  expect(codexPrice("gpt-6.3-astra", 2000, 100, 270000)).toBeCloseTo(
    (2000 * 8 + 100 * 40 + 270000 * 0.4) / 1e6,
    12,
  );
  expect(codexPrice("gpt-6.3-astra", 2001, 100, 270000)).toBeCloseTo(
    (2001 * 16 + 100 * 60 + 270000 * 0.8) / 1e6,
    12,
  );
});
