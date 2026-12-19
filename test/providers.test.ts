import { appendFileSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, expect, it } from "vitest";
import { buildProfile } from "../src/artifact/profile.js";
import { resolveSession } from "../src/cli/resolve-session.js";
import { LiveCollector } from "../src/live/collector.js";

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "ai-profiler-"));
});
afterEach(() => rmSync(dir, { recursive: true, force: true }));

const id = "01912345-1111-2222-3333-444444444444";
const start = new Date(2026, 9, 1, 12).getTime();
function profile(transcriptPath: string, conversation?: string) {
  return buildProfile({
    sessionId: id,
    transcriptPath,
    generatorVersion: "test",
    profilerDir: dir,
    ...(conversation && { conversation }),
  });
}
function rollout() {
  const path = join(dir, "rollout-2026-10-01T12-00-00-" + id + ".jsonl");
  const info = {
    total_token_usage: { total_tokens: 110 },
    last_token_usage: {
      input_tokens: 100,
      cached_input_tokens: 80,
      output_tokens: 10,
      reasoning_output_tokens: 3,
    },
  };
  const rows = [
    ["session_meta", { cwd: "/project" }],
    ["turn_context", { model: "gpt-5" }],
    ["event_msg", { type: "task_started" }],
    [
      "response_item",
      { type: "message", role: "user", content: [{ type: "input_text", text: "Check login" }] },
    ],
    ["event_msg", { type: "user_message", message: "Check login" }],
    [
      "response_item",
      { type: "function_call", call_id: "c", name: "exec_command", arguments: '{"cmd":"pwd"}' },
    ],
    ["response_item", { type: "function_call_output", call_id: "c", output: "/project" }],
    [
      "response_item",
      { type: "message", role: "assistant", content: [{ type: "output_text", text: "Done" }] },
    ],
    ["event_msg", { type: "token_count", info }],
    ["event_msg", { type: "token_count", info }],
  ];
  writeFileSync(
    path,
    rows
      .map(
        ([type, payload], i) =>
          JSON.stringify({ timestamp: new Date(start + i * 1000), type, payload }) + "\n",
      )
      .join(""),
  );
  return path;
}

it("resolves Codex UUIDs and search text and profiles tool calls and cached usage once", async () => {
  const filePath = rollout();
  for (const query of [id.slice(0, 8), "Check login"]) {
    expect(await resolveSession(query, join(dir, "claude"), dir)).toEqual({ status: "found", filePath, id });
  }
  const p = await profile(filePath);
  expect(p.session).toMatchObject({
    provider: "codex",
    turnCount: 1,
    projectPath: "/project",
    models: ["gpt-5"],
  });
  expect(p.tools[0]).toMatchObject({ name: "exec_command", calls: 1, totalMs: 1000 });
  expect(p.tokens.totals).toMatchObject({ input: 20, cacheRead: 80, output: 10, thinking: 3 });
  expect(p.hooks).toBeNull();
});

it("tracks Codex turns and incremental usage without attributing a Claude process", async () => {
  const path = rollout();
  const live = new LiveCollector({
    projectsDir: join(dir, "claude"),
    codexDir: dir,
    registryDir: dir,
    now: () => start + 12000,
    sampleProcs: async () => new Map(),
    hooksInstalled: () => false,
  });
  expect((await live.collect()).sessions[0]).toMatchObject({
    source: "codex",
    state: "busy",
    pid: null,
    tokensToday: 110,
  });
  appendFileSync(
    path,
    JSON.stringify({
      timestamp: new Date(start + 11000),
      type: "event_msg",
      payload: { type: "task_complete" },
    }) + "\n",
  );
  expect((await live.collect()).sessions[0]).toMatchObject({ state: "ended", tokensToday: 110 });
  expect((await live.profileFor(id)).session.provider).toBe("codex");
});

it("requires selection for multiple ChatGPT chats and follows the selected branch", async () => {
  const path = join(dir, "conversations.json");
  const msg = (role: string, text: string, create_time: number) => ({
    author: { role },
    content: { parts: [text] },
    create_time,
    metadata: { model_slug: "gpt-4o" },
  });
  const mapping = {
    root: { parent: null },
    a: { parent: "root", message: msg("user", "Hi", 100) },
    b: { parent: "a", message: msg("assistant", "Hello", 102) },
    c: { parent: "a", message: msg("assistant", "Discarded", 111) },
  };
  writeFileSync(
    path,
    JSON.stringify(["First", "Second"].map((title) => ({ title, id: title, mapping, current_node: "b" }))),
  );
  await expect(profile(path)).rejects.toThrow("--conversation");
  const p = await profile(path, "Sec");
  expect(p.session).toMatchObject({
    provider: "chatgpt",
    title: "Second",
    sessionId: "Second",
    messageCount: 2,
    spanMs: 2000,
  });
  expect(JSON.stringify(p)).not.toContain("Discarded");
});

it("imports OpenAI-compatible messages in JSON and JSONL without inventing timestamps", async () => {
  const rows = [
    { role: "user", content: "Hi" },
    {
      role: "assistant",
      content: "Hello",
      model: "local",
      usage: { prompt_tokens: 6, completion_tokens: 2 },
    },
  ];
  for (const ext of ["json", "jsonl"]) {
    const path = join(dir, "chat." + ext);
    writeFileSync(
      path,
      ext === "json" ? JSON.stringify({ messages: rows }) : rows.map((r) => JSON.stringify(r)).join("\n"),
    );
    const p = await profile(path);
    expect(p.session).toMatchObject({ provider: "generic", startedAt: null, turnCount: 1 });
    expect(p.tokens.totals).toMatchObject({ input: 6, output: 2 });
  }
});

it("reads Codex event-only transcripts", async () => {
  const path = join(dir, "events.jsonl");
  writeFileSync(
    path,
    ["user_message", "agent_message"]
      .map((type, index) =>
        JSON.stringify({
          type: "event_msg",
          timestamp: new Date(start + index * 1000),
          payload: { type, message: "Hello" },
        }),
      )
      .join("\n"),
  );
  expect((await profile(path)).session).toMatchObject({
    provider: "codex",
    title: "Hello",
    turnCount: 1,
    messageCount: 2,
  });
});

it("reconciles live Codex text estimates with the first usage record and ignores mirrored counts", async () => {
  const path = join(dir, "rollout-2026-10-01T12-00-00-" + id + ".jsonl");
  const push = (type: string, payload: unknown) =>
    appendFileSync(path, JSON.stringify({ timestamp: new Date(start), type, payload }) + "\n");
  const live = new LiveCollector({
    projectsDir: join(dir, "claude"),
    codexDir: dir,
    registryDir: dir,
    now: () => start + 12000,
    sampleProcs: async () => new Map(),
    hooksInstalled: () => false,
  });
  push("turn_context", { model: "gpt-5.3-codex" });
  push("event_msg", { type: "task_started" });
  push("event_msg", { type: "user_message", message: "question" });
  push("response_item", { type: "message", role: "user", content: "question" });
  push("response_item", { type: "message", role: "assistant", content: "reply" });
  const provisional = await live.collect();
  expect(provisional.sessions[0]).toMatchObject({
    tokensToday: 0,
    costUsd: null,
    estimate: { input: 2, output: 2, basis: "characters", tokensToday: 4, models: ["gpt-5.3-codex"] },
  });
  expect(provisional.today.estimate?.costUsd).toBeCloseTo((2 * 1.75 + 2 * 14) / 1e6, 12);
  const usage = {
    input_tokens: 100,
    cached_input_tokens: 60,
    output_tokens: 8,
    reasoning_output_tokens: 6,
    total_tokens: 108,
  };
  const entry = { response_id: "r1", model: "gpt-5.3-codex", usage, thread_token_usage: usage };
  push("token_usage_record", entry);
  const reported = await live.collect();
  expect(reported.sessions[0]).toMatchObject({
    tokens: { input: 40, output: 8, cacheRead: 60 },
    estimate: { input: 0, output: 0, tokensToday: 0, basis: "usage" },
  });
  expect(reported.today.tokens).toBe(108);
  const firstCost = (40 * 1.75 + 60 * 0.175 + 8 * 14) / 1e6;
  expect(reported.today.estimate?.costUsd).toBeCloseTo(firstCost, 12);
  push("token_usage_record", entry);
  push("response_item", { type: "function_call_output", call_id: "tool", output: "file" });
  push("event_msg", {
    type: "token_count",
    info: { last_token_usage: usage, total_token_usage: { total_tokens: 1234 } },
  });
  const duringTool = await live.collect();
  expect(duringTool.today.tokens).toBe(108);
  expect(duringTool.today.estimate?.tokens).toBe(1);
  push("turn_context", { model: "gpt-5.4-2026-03-05" });
  push("event_msg", {
    type: "token_count",
    info: {
      last_token_usage: { input_tokens: 4, output_tokens: 1 },
      total_token_usage: { total_tokens: 1239 },
    },
  });
  const end = await live.collect();
  expect(end.today.tokens).toBe(113);
  expect(end.today.estimate?.tokens).toBe(0);
  expect(end.today.estimate?.costUsd).toBeCloseTo(firstCost + 25 / 1e6, 12);
  expect(end.sessions[0]?.estimate?.models).toEqual(["gpt-5.3-codex", "gpt-5.4"]);
  expect((await live.profileFor(id)).tokens.totals).toMatchObject({ input: 44, output: 9, cacheRead: 60 });
});
