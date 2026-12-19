import { chatEstimate } from "./estimates.js";
import { readFileSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { BURN_MINUTES, type LiveSession } from "./protocol.js";
import { emptyTokens } from "./transcript-state.js";

export function chatGPTStatusPath(): string {
  return join(homedir(), ".ai-profiler", "live", "chatgpt.json");
}

// The macOS observer renews this file every six seconds. Never keep showing
// a response as running after the observer quits or loses permission.
export function readChatGPT(path: string, now: number): LiveSession[] {
  try {
    const stat = statSync(path);
    if (!stat.isFile() || stat.size > 65536 || Math.abs(now - stat.mtimeMs) > 15000) return [];
    const rows: unknown = JSON.parse(readFileSync(path, "utf8"));
    if (!Array.isArray(rows)) return [];
    const sessions: LiveSession[] = [];
    const ids = new Set<string>();
    for (const row of rows) {
      if (!row || typeof row !== "object") continue;
      const { id, client, startedAt, changedAt, state, durationsMs, interrupted } = row;
      if (
        typeof id !== "string" ||
        !/^(chatgpt|claude)-[a-f0-9-]{36}$/.test(id) ||
        ids.has(id) ||
        typeof client !== "string" ||
        !/^[A-Za-z]{2,16}$/.test(client) ||
        !["busy", "idle", "ended"].includes(state) ||
        !Number.isSafeInteger(startedAt) ||
        !Number.isSafeInteger(changedAt) ||
        startedAt < 0 ||
        changedAt < startedAt ||
        changedAt > now + 1000 ||
        !Number.isSafeInteger(interrupted) ||
        interrupted < 0 ||
        !Array.isArray(durationsMs) ||
        durationsMs.length > 100 ||
        !durationsMs.every((ms) => Number.isSafeInteger(ms) && ms >= 0 && ms <= 86400000)
      )
        continue;
      ids.add(id);
      const source = id.startsWith("claude-") ? "claude" : "chatgpt";
      const estimate = chatEstimate(
        row,
        source,
        durationsMs,
        state === "busy" ? Math.max(0, now - changedAt) : null,
      );
      sessions.push({
        estimate,
        id,
        title: (source === "claude" ? "Claude" : "ChatGPT") + " · " + client,
        source,
        state,
        startedAt,
        lastActivityAt: changedAt,
        [source]: { client, durationsMs, interrupted },
        pid: null,
        cwd: null,
        model: null,
        tokens: emptyTokens(),
        tokensToday: 0,
        contextTokens: null,
        costUsd: null,
        subagents: 0,
        cpuPct: null,
        rssMb: null,
        activity: null,
        burn: Array(BURN_MINUTES).fill(0),
        transcriptPath: null,
      });
    }
    return sessions;
  } catch {
    return [];
  }
}
