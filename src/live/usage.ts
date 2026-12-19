import { createReadStream, readFileSync, readdirSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { codexSessionsDir } from "../parse/paths.js";
import { chatGPTStatusPath, readChatGPT } from "./chatgpt.js";
import { chatEstimate, type ClaudeEstimator } from "./estimates.js";
import { CodexLive, type CodexUsage } from "./codex.js";
import { TranscriptState } from "./transcript-state.js";

const names = ["Claude Code", "Codex", "ChatGPT", "Claude Chat"];
function row(tool: string) {
  return { tool, tokens: 0, costUsd: 0, estimatedTokens: false, estimatedCost: false, observed: false };
}

interface Options {
  now?: number;
  projects?: string;
  codex?: string;
  chats?: string;
  status?: string;
}

interface Cached<T> {
  stamp: string;
  skipped: number;
  data: T;
}
type ClaudeFile = {
  entries: ReturnType<typeof entriesOf>;
  until: number;
  costUsd: number | undefined;
};
function entriesOf(estimator: ClaudeEstimator) {
  return [...estimator.entries()];
}

// Keep only accounting records between refreshes. Replay them through the same
// date filters and cross-file deduplication even when a file disappears.
export class UsageCache {
  claude = new Map<string, Cached<ClaudeFile>>();
  codex = new Map<string, Cached<CodexUsage[]>>();
}

export async function serveUsage(write: (line: string) => void) {
  const cache = new UsageCache();
  const commands = createInterface({ input: process.stdin });
  for await (const line of commands) {
    if (line === '{"cmd":"refresh"}') write(JSON.stringify(await usageReport({}, cache)) + "\n");
  }
  return 0;
}

export async function usageReport(options: Options = {}, cache?: UsageCache) {
  const asOf = options.now ?? Date.now();
  const d = new Date(asOf);
  const start = (day: number) => new Date(d.getFullYear(), d.getMonth(), day).getTime();
  const periods = [
    { label: "Today", start: start(d.getDate()) },
    { label: "Last 7 days", start: start(d.getDate() - 6) },
    { label: "This month", start: start(1) },
  ].map((p) => ({ ...p, rows: names.map(row), total: row("All tools") }));
  const since = Math.min(...periods.map((p) => p.start));
  let skipped = 0;
  function add(
    tool: number,
    at: number,
    tokens: number,
    cost: number,
    estimatedTokens: boolean,
    estimatedCost: boolean,
  ) {
    if (!(at >= since && at <= asOf) || (!tokens && !cost)) return;
    for (const period of periods)
      if (at >= period.start) {
        for (const target of [period.rows[tool]!, period.total]) {
          target.observed = true;
          target.tokens += tokens;
          target.costUsd += cost;
          target.estimatedTokens ||= estimatedTokens;
          target.estimatedCost ||= estimatedCost;
        }
      }
  }
  function* files(dir: string, suffix: string): Generator<string> {
    try {
      for (const f of readdirSync(dir, { withFileTypes: true })) {
        if (f.name.startsWith(".")) continue;
        const path = join(dir, f.name);
        if (f.isDirectory()) yield* files(path, suffix);
        else if (f.isFile() && f.name.endsWith(suffix)) yield path;
      }
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") skipped++;
    }
  }
  async function scan(path: string, feed: (r: Record<string, unknown>) => void) {
    try {
      const lines = createInterface({ input: createReadStream(path), crlfDelay: Infinity });
      for await (const line of lines) {
        if (!line.trim()) continue;
        try {
          const item = JSON.parse(line);
          if (item && typeof item === "object") feed(item);
        } catch {
          skipped++;
        }
      }
    } catch {
      skipped++;
    }
  }
  const stamps = new Map<string, string>();
  function recent(path: string) {
    try {
      const st = statSync(path);
      stamps.set(path, [st.ino, st.size, st.mtimeMs, st.ctimeMs].join(":"));
      return st.mtimeMs >= since;
    } catch {
      skipped++;
      return false;
    }
  }
  async function cached<T>(path: string, store: Map<string, Cached<T>> | undefined, read: () => Promise<T>) {
    if (!store) return read();
    const stamp = stamps.get(path);
    const previous = store.get(path);
    if (previous && previous.stamp === stamp) {
      skipped += previous.skipped;
      return previous.data;
    }
    const before = skipped;
    const data = await read();
    if (stamp) store.set(path, { stamp, data, skipped: skipped - before });
    return data;
  }
  function claudeFile(path: string) {
    return cached(path, cache?.claude, async () => {
      const state = new TranscriptState();
      let until = 0;
      await scan(path, (r) => {
        state.feed(r);
        if (r.type === "cost-state" && typeof r.totalCostUSD === "number" && r.totalCostUSD >= 0)
          until = state.lastAt ?? 0;
      });
      return { entries: entriesOf(state.estimator!), until, costUsd: state.costUsd };
    });
  }
  const requests = new Map<string, string>();
  const groups = new Map<string, string[]>();
  for (const path of files(options.projects ?? join(homedir(), ".claude", "projects"), ".jsonl")) {
    const parent = path.replace(/\/subagents\/.*$/, ".jsonl");
    const paths = groups.get(parent) ?? [];
    paths.push(path);
    groups.set(parent, paths);
  }
  for (const [parent, paths] of groups) {
    let active = false;
    for (const path of paths) if (recent(path)) active = true;
    if (!active) continue;
    const main: ClaudeFile = paths.includes(parent)
      ? await claudeFile(parent)
      : { entries: [], until: 0, costUsd: undefined };
    const until = main.until;
    // Parent checkpoints include subagents. Split a cumulative total by the
    // modeled share only when a reporting boundary intersects covered requests.
    const covered = new Map<number, number>();
    let duplicateWeight = 0;
    function consume(state: ClaudeFile) {
      for (const r of state.entries) {
        const paid = main.costUsd != null && (state === main ? r.covered : r.at <= until);
        if (typeof r.id === "string" && r.id && r.at && r.tokens) {
          if (requests.has(r.id)) {
            if (paid && requests.get(r.id) !== parent) duplicateWeight += r.amount;
            continue;
          }
          requests.set(r.id, parent);
        }
        add(0, r.at, r.tokens, paid ? 0 : r.amount, r.missingInput + r.missingOutput > 0, !paid);
        if (paid && r.at && r.amount) {
          const day = new Date(r.at).setHours(0, 0, 0, 0);
          covered.set(day, (covered.get(day) ?? 0) + r.amount);
        }
      }
    }
    consume(main);
    for (const path of paths)
      if (path !== parent) {
        consume(await claudeFile(path));
      }
    if (main.costUsd) {
      const weight = [...covered.values()].reduce((a, b) => a + b, duplicateWeight);
      if (!weight) add(0, until, 0, main.costUsd, false, false);
      else
        for (const [day, value] of covered)
          add(0, day, 0, (main.costUsd * value) / weight, false, covered.size > 1 || duplicateWeight > 0);
    }
  }
  const responses = new Set<string>();
  for (const path of files(options.codex ?? codexSessionsDir(), ".jsonl")) {
    if (!recent(path)) continue;
    const entries = await cached(path, cache?.codex, async () => {
      const records: CodexUsage[] = [];
      const live = new CodexLive((...args) => records.push(args));
      await scan(path, (r) => live.feed(r));
      live.finish();
      return records;
    });
    for (const [at, n, c, e, id] of entries) {
      if (typeof id === "string" && id && at) {
        if (responses.has(id)) continue;
        responses.add(id);
      }
      add(1, at, n, c, e, true);
    }
  }
  if (cache)
    for (const store of [cache.claude, cache.codex]) {
      for (const path of store.keys()) if (!stamps.has(path)) store.delete(path);
    }
  const chats = new Map<string, { at: number; tokens: number; cost: number }>();
  for (const path of files(options.chats ?? join(homedir(), ".ai-profiler", "usage", "chats"), ".json")) {
    try {
      const item = JSON.parse(readFileSync(path, "utf8"));
      if (!/^(claude|chatgpt)-[a-f0-9-]{36}$/.test(item.id) || !Number.isSafeInteger(item.startedAt))
        continue;
      const estimate = chatEstimate(item, item.id.startsWith("claude-") ? "claude" : "chatgpt", [], null);
      chats.set(item.id, {
        at: item.startedAt,
        tokens: estimate.input + estimate.output,
        cost: estimate.costUsd,
      });
    } catch {
      skipped++;
    }
  }
  for (const s of readChatGPT(options.status ?? chatGPTStatusPath(), asOf)) {
    const e = s.estimate;
    if (e && s.startedAt != null)
      chats.set(s.id, { at: s.startedAt, tokens: e.input + e.output, cost: e.costUsd });
  }
  for (const [id, v] of chats) add(id.startsWith("claude-") ? 3 : 2, v.at, v.tokens, v.cost, true, true);
  return { asOf, periods, skipped };
}

export function usageTable(report: Awaited<ReturnType<typeof usageReport>>) {
  const columns = report.periods.map((p) => [
    p.label,
    ...[...p.rows, p.total].map((r) =>
      r.observed
        ? (r.tokens ? (r.estimatedTokens ? "≈" : "") + r.tokens.toLocaleString("en-US") : "—") +
          " / " +
          (r.estimatedCost ? "≈" : "") +
          (r.costUsd > 0 && r.costUsd < 0.01 ? "<$0.01" : "$" + r.costUsd.toFixed(2))
        : "—",
    ),
  ]);
  return (
    ["Tool", ...names, "All tools"]
      .map((name, i) => name.padEnd(13) + columns.map((c) => c[i]!.padStart(32)).join(""))
      .join("\n") +
    "\nTokens / USD    ≈ includes estimates    — no observations" +
    (report.skipped ? "\nSkipped records or files: " + report.skipped : "")
  );
}
