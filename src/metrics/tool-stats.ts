import type { ToolUseEvent } from "../model/events.js";
import { computeBashCommandGroups, computeBashGroups, type BashGroupStat } from "./bash-groups.js";
import { mergeIntervals, type Interval } from "./interval.js";
import { median, percentile } from "./percentiles.js";

export type ToolKind = "builtin" | "mcp" | "task";

export interface ToolCall {
  id: string;
  name: string;
  turnIndex: number;
  startedAt: string | null;
  durationMs: number | null;
  inputPreview: string;
}

export interface ToolStat {
  name: string;
  kind: ToolKind;
  mcpServer: string | undefined;
  calls: number;
  totalMs: number;
  typicalMs: number;
  medianMs: number;
  p90Ms: number;
  maxMs: number;
  unfinishedCount: number;
  /**
   * Share of the session's wall-clock time during which at least one call of
   * this tool was running. Unlike `totalMs`, parallel calls count once, so
   * this never passes 1 the way a sum of overlapping calls does.
   */
  pctOfSession: number;
  callRefs: ToolCall[];
  /**
   * Only populated for `name === "Bash"`: the calls grouped by recipe — the
   * set of real commands each call ran — reconciling to this tool's own total.
   */
  bashGroups?: BashGroupStat[];
  /**
   * Only populated for `name === "Bash"`: the same calls keyed by individual
   * command, each counted towards every command it ran. Deliberately
   * over-sums; see `computeBashCommandGroups`.
   */
  bashCommands?: BashGroupStat[];
}

// Large enough that the call-detail pane's JSON.parse succeeds on realistic
// tool inputs (e.g. AskUserQuestion's multi-question payloads), not just the
// short ones — the table row still truncates further via NAME_WIDTH
// (ToolDetail.tsx).
const INPUT_PREVIEW_MAX_CHARS = 4000;

function classifyKind(name: string): { kind: ToolKind; mcpServer: string | undefined } {
  if (name === "Task") return { kind: "task", mcpServer: undefined };
  if (name.startsWith("mcp__")) {
    const [, server] = name.split("__");
    return { kind: "mcp", mcpServer: server };
  }
  return { kind: "builtin", mcpServer: undefined };
}

/**
 * How long at least one of `events` was running: overlapping calls (parallel
 * or background Bash, concurrent subagents) count once (FR8). A call with no
 * start time cannot be placed, so its duration is added on its own.
 */
function wallClockMs(events: ToolUseEvent[]): number {
  const intervals: Interval[] = [];
  let unplaced = 0;
  for (const event of events) {
    if (event.durationMs === null) continue;
    const startMs = event.startedAt === null ? Number.NaN : Date.parse(event.startedAt);
    if (Number.isNaN(startMs)) unplaced += event.durationMs;
    else intervals.push({ startMs, endMs: startMs + event.durationMs });
  }
  return mergeIntervals(intervals).reduce((sum, i) => sum + i.endMs - i.startMs, unplaced);
}

function truncateInputPreview(input: unknown): string {
  const raw = typeof input === "string" ? input : JSON.stringify(input ?? null);
  return raw.length > INPUT_PREVIEW_MAX_CHARS ? raw.slice(0, INPUT_PREVIEW_MAX_CHARS) : raw;
}

/**
 * Groups matched tool_use events by name and computes the outlier-resistant
 * stats the tool table needs: median/p90/max alongside the raw sum, so a
 * single stuck call never masquerades as the tool's typical cost (FR11, FR12).
 */
export function computeToolStats(toolUses: ToolUseEvent[], spanMs: number): ToolStat[] {
  const byName = new Map<string, ToolUseEvent[]>();
  for (const event of toolUses) {
    const group = byName.get(event.name);
    if (group) {
      group.push(event);
    } else {
      byName.set(event.name, [event]);
    }
  }

  const stats: ToolStat[] = [];

  for (const [name, events] of byName) {
    const { kind, mcpServer } = classifyKind(name);
    const durations = events
      .map((e) => e.durationMs)
      .filter((d): d is number => d !== null)
      .sort((a, b) => a - b);

    const medianMs = median(durations);
    const p90Ms = percentile(durations, 0.9);
    const maxMs = durations.length > 0 ? (durations[durations.length - 1] as number) : 0;
    const totalMs = durations.reduce((sum, d) => sum + d, 0);
    const unfinishedCount = events.filter((e) => e.unfinished).length;

    const callRefs: ToolCall[] = events.map((event) => ({
      id: event.id,
      name: event.name,
      turnIndex: event.turnIndex,
      startedAt: event.startedAt,
      durationMs: event.durationMs,
      inputPreview: truncateInputPreview(event.input),
    }));

    stats.push({
      name,
      kind,
      mcpServer,
      calls: events.length,
      totalMs,
      typicalMs: medianMs * events.length,
      medianMs,
      p90Ms,
      maxMs,
      unfinishedCount,
      pctOfSession: spanMs > 0 ? wallClockMs(events) / spanMs : 0,
      callRefs,
      ...(name === "Bash"
        ? { bashGroups: computeBashGroups(events), bashCommands: computeBashCommandGroups(events) }
        : {}),
    });
  }

  return stats.sort((a, b) => b.totalMs - a.totalMs);
}
