import { afterEach, expect, it } from "vitest";
import { mkdtempSync, mkdirSync, rmSync, writeFileSync, utimesSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { UsageCache, usageReport, usageTable } from "./usage.js";

const roots: string[] = [];
afterEach(() => {
  for (const root of roots.splice(0)) rmSync(root, { recursive: true, force: true });
});
function fixture() {
  const root = mkdtempSync(join(tmpdir(), "aip-usage-"));
  roots.push(root);
  const [projects, codex, chats] = ["projects", "sessions", "chats"].map((n) => join(root, n));
  for (const dir of [projects, codex, chats]) mkdirSync(dir);
  return {
    projects,
    codex,
    chats,
    status: join(root, "status.json"),
    now: new Date(2024, 3, 2, 12).getTime(),
  };
}
const at = (day: number) => new Date(2024, 3, day).toISOString();
function log(path: string, rows: unknown[]) {
  writeFileSync(path, rows.map((r) => JSON.stringify(r)).join("\n"));
}

it("uses local midnight across month and DST boundaries and counts cached Codex input once", async () => {
  const opts = fixture();
  const usage = { input_tokens: 100, cached_input_tokens: 50, output_tokens: 10 };
  const rows = [-5, -4, 1, 2, 3].map((day) => ({
    type: "token_usage_record",
    timestamp: at(day),
    payload: { usage, response_id: String(day) },
  }));
  log(join(opts.codex, "rollout-a.jsonl"), rows);
  log(join(opts.codex, "rollout-b.jsonl"), [rows[3]]);
  const report = await usageReport(opts);
  expect(report.periods.map((p) => p.total.tokens)).toEqual([110, 330, 220]);
  expect(report.periods[0].total.costUsd).toBeCloseTo((50 * 1.75 + 50 * 0.175 + 10 * 14) / 1e6, 9);
  expect(report.periods[0].total.estimatedTokens).toBe(false);
  expect(usageTable(report)).toContain("110 / ≈<$0.01");
});

it("apportions reported Claude cost, includes subagents once and estimates later work", async () => {
  const opts = fixture();
  const message = (day: number, id: string) => ({
    type: "assistant",
    requestId: id,
    timestamp: at(day),
    message: { model: "claude-sonnet-4-6", usage: { input_tokens: 100, output_tokens: 0 } },
  });
  mkdirSync(join(opts.projects, "main/subagents"), { recursive: true });
  log(join(opts.projects, "main.jsonl"), [
    message(1, "a"),
    message(1, "a"),
    message(2, "b"),
    { type: "cost-state", totalCostUSD: 3 },
    { ...message(2, "c"), message: { content: "abcdefgh" } },
  ]);
  log(join(opts.projects, "main/subagents/agent-1.jsonl"), [message(2, "d"), message(1, "a")]);
  const { periods } = await usageReport(opts);
  expect(periods[0].total.tokens).toBe(202);
  expect(periods[0].total.costUsd).toBeCloseTo(2.00003, 8);
  expect(periods[2].total.costUsd).toBeCloseTo(3.00003, 8);
  expect(periods[2].total.estimatedTokens).toBe(true);
});

it("merges live and saved chat runs by ID and retains completed totals after shutdown", async () => {
  const opts = fixture();
  const id = "chatgpt-" + crypto.randomUUID();
  const saved = { id, startedAt: Date.parse(at(2)), timedCount: 1, timedMs: 1000 };
  writeFileSync(join(opts.chats, "a.json"), JSON.stringify(saved));
  writeFileSync(
    join(opts.chats, "b.json"),
    JSON.stringify({ ...saved, id: "claude-" + crypto.randomUUID(), startedAt: Date.parse(at(1)) }),
  );
  writeFileSync(
    opts.status,
    JSON.stringify([
      {
        ...saved,
        client: "Mac",
        changedAt: opts.now - 1000,
        state: "busy",
        durationsMs: [1000],
        interrupted: 0,
      },
    ]),
  );
  utimesSync(opts.status, new Date(opts.now), new Date(opts.now));
  const { periods } = await usageReport(opts);
  expect(periods[0].total.tokens).toBe(250);
  expect(periods[1].total.tokens).toBe(375);
  expect(periods[0].rows[3].observed).toBe(false);
  expect((await usageReport({ ...opts, now: opts.now + 16000 })).periods[0].total.tokens).toBe(125);
});

it("reuses unchanged files, replaces estimates, and removes deleted sessions across midnight", async () => {
  const opts = fixture();
  const cache = new UsageCache();
  const codex = join(opts.codex, "rollout.jsonl");
  const claude = join(opts.projects, "main.jsonl");
  const prompt = { type: "event_msg", timestamp: at(2), payload: { type: "user_message", message: "test" } };
  log(codex, [prompt]);
  log(claude, [
    {
      type: "assistant",
      timestamp: at(2),
      requestId: "req",
      message: { usage: { input_tokens: 10, output_tokens: 5 } },
    },
  ]);
  const read = async () => {
    const report = await usageReport(opts, cache);
    expect(report).toEqual(await usageReport(opts));
    return report.periods.map((p) => p.total.tokens);
  };
  expect(await read()).toEqual([16, 16, 16]);
  const first = cache.claude.get(claude);
  expect(first).toBeDefined();
  log(codex, [
    prompt,
    {
      type: "token_usage_record",
      timestamp: at(2),
      payload: { usage: { input_tokens: 80, output_tokens: 5 } },
    },
  ]);
  expect(await read()).toEqual([100, 100, 100]);
  expect(cache.claude.get(claude)).toBe(first);
  opts.now = Date.parse(at(3));
  expect(await read()).toEqual([0, 100, 100]);
  rmSync(claude);
  expect(await read()).toEqual([0, 85, 85]);
  expect(cache.claude.size).toBe(0);
});

it("updates the cost of a running chat even with unchanged status files", async () => {
  const opts = fixture();
  const cache = new UsageCache();
  writeFileSync(
    opts.status,
    JSON.stringify([
      {
        id: "claude-" + crypto.randomUUID(),
        client: "Mac",
        startedAt: opts.now - 1000,
        changedAt: opts.now - 1000,
        state: "busy",
        durationsMs: [],
        interrupted: 0,
      },
    ]),
  );
  utimesSync(opts.status, new Date(opts.now), new Date(opts.now));
  const before = await usageReport(opts, cache);
  opts.now += 5000;
  const after = await usageReport(opts, cache);
  expect(after.periods[0].total.tokens - before.periods[0].total.tokens).toBe(125);
  expect(after.periods[0].total.costUsd).toBeGreaterThan(before.periods[0].total.costUsd);
});
