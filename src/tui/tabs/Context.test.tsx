import { render } from "ink-testing-library";
import { createElement } from "react";
import { describe, expect, it, vi } from "vitest";
import type { Profile } from "../../artifact/profile.js";
import type { ContextPoint } from "../../metrics/context.js";
import { setTerminalSize } from "../../../test/helpers/terminal.js";
import { ContextScreen } from "./Context.js";

function makePoint(overrides: Partial<ContextPoint> = {}): ContextPoint {
  return {
    turnIndex: 0,
    at: "2026-01-01T00:00:00.000Z",
    cacheReadTokens: 100,
    cacheCreateTokens: 0,
    outputTokens: 50,
    thinkingTokens: 10,
    ...overrides,
  };
}

function makeProfile(overrides: Partial<Profile> = {}): Profile {
  return {
    schemaVersion: "0.2",
    generatedAt: "2026-01-01T00:00:00.000Z",
    generator: { name: "ai-profiler", version: "0.1.0" },
    session: {
      sessionId: "aaaaaaaa-0000-0000-0000-000000000000",
      transcriptPath: "/tmp/a.jsonl",
      projectPath: "/tmp",
      gitBranch: undefined,
      title: undefined,
      startedAt: "2026-01-01T00:00:00.000Z",
      endedAt: "2026-01-01T00:10:00.000Z",
      spanMs: 600_000,
      ccVersions: [],
      models: [],
      turnCount: 3,
      messageCount: 3,
      isSidechain: false,
    },
    timeline: {
      modelMs: 0,
      toolsMs: 0,
      userMs: 0,
      unaccountedMs: 600_000,
      spanMs: 600_000,
      toolsIncludeApprovals: true,
      precision: "derived",
      userGaps: [],
      unaccountedCauses: [],
    },
    modelBreakdown: {
      totalMs: 3000,
      phases: [
        { kind: "thinking", position: "first", ms: 2000, pctOfModel: 2 / 3, slices: 2, suspectMs: 0 },
        { kind: "text", position: "continuation", ms: 1000, pctOfModel: 1 / 3, slices: 1, suspectMs: 0 },
      ],
      requests: [
        {
          key: "req_1",
          requestId: "req_1",
          index: 0,
          turnIndex: 0,
          at: "2026-01-01T00:00:01.000Z",
          model: "claude-sonnet-5",
          effort: "high",
          stopReason: "end_turn",
          totalMs: 3000,
          firstBlockMs: 2000,
          continuationMs: 1000,
          outputTokens: 900,
          thinkingTokens: 300,
          contextTokens: 50_000,
          tokensPerSec: 300,
          blocks: ["thinking", "text"],
          cause: { kind: "prompt", name: null },
          suspect: null,
          preview: "a short reply",
        },
      ],
      suspect: [],
      suspectMs: 0,
      stallThresholdTokensPerSec: 1,
      byCause: [{ key: "after your prompt", ms: 3000, requests: 1, pctOfModel: 1 }],
      byModel: [{ key: "claude-sonnet-5", ms: 3000, requests: 1, pctOfModel: 1 }],
      byEffort: [{ key: "high", ms: 3000, requests: 1, pctOfModel: 1 }],
      coverage: { requestsWithBlockSplit: 1, totalRequests: 1 },
      precision: "measured",
    },
    tools: [],
    subagents: [],
    tokens: { byModel: {}, totals: { input: 0, output: 0, thinking: 0, cacheRead: 0, cacheCreate1h: 0, cacheCreate5m: 0 } },
    cost: null,
    context: { turns: [] },
    prompts: [],
    hooks: null,
    phases: null,
    diagnostics: { skippedLines: 0, unknownRecordTypes: {}, unmatchedToolUses: 0, versionsSeen: [] },
    ...overrides,
  };
}

describe("ContextScreen", () => {
  it("context tab scrolls on a short terminal", async () => {
    const profile = makeProfile({
      context: {
        turns: Array.from({ length: 12 }, (_, i) => makePoint({ turnIndex: i, cacheReadTokens: 1000 * (i + 1) })),
      },
    });
    const app = render(createElement(ContextScreen, { profile, nav: {} as never }));
    setTerminalSize(app.stdout, { rows: 16 });
    // Wait for the frames themselves, not a fixed time: the view measures its
    // content in an effect, so the hint below it comes a render later.
    await vi.waitFor(() => expect(app.lastFrame()).toMatch(/↓ \d+ more/));
    expect(app.lastFrame()).not.toContain("All tokens");

    for (let i = 0; i < 40 && !app.lastFrame()?.includes("All tokens"); i++) {
      const before = app.lastFrame();
      app.stdin.write("\u001B[B");
      await vi.waitFor(() => expect(app.lastFrame()).not.toBe(before));
    }
    expect(app.lastFrame()).toContain("All tokens");
    expect(app.lastFrame()).not.toMatch(/↓ \d+ more/);
  });

  it("ends with the shared key hint", () => {
    const { lastFrame } = render(createElement(ContextScreen, { profile: makeProfile(), nav: {} as never }));
    expect(lastFrame()).toContain("i info · q quit");
  });

  it("shows min/max/final for the cache-read series", () => {
    const points = [
      makePoint({ turnIndex: 0, cacheReadTokens: 100 }),
      makePoint({ turnIndex: 1, cacheReadTokens: 500 }),
      makePoint({ turnIndex: 2, cacheReadTokens: 50 }),
    ];
    const profile = makeProfile({ context: { turns: points } });
    const { lastFrame } = render(createElement(ContextScreen, { profile, nav: {} as never }));
    const frame = lastFrame() ?? "";
    expect(frame).toContain("min 50");
    expect(frame).toContain("max 500");
    expect(frame).toContain("final 50");
  });

  it("renders a 900+-turn series as a single fixed-width line without wrapping", () => {
    const points = Array.from({ length: 950 }, (_, i) => makePoint({ turnIndex: i, cacheReadTokens: i * 10 }));
    const profile = makeProfile({ context: { turns: points }, session: { ...makeProfile().session, turnCount: 950 } });
    const { lastFrame } = render(createElement(ContextScreen, { profile, nav: {} as never }));
    const frame = lastFrame() ?? "";
    const lines = frame.split("\n");
    // no line should balloon to anywhere near 950 chars — Sparkline caps at a fixed width
    for (const line of lines) {
      expect([...line].length).toBeLessThan(120);
    }
    expect(frame).toContain("950 assistant turns");
  });

  it("handles an empty context series without crashing", () => {
    const profile = makeProfile();
    const { lastFrame } = render(createElement(ContextScreen, { profile, nav: {} as never }));
    expect(lastFrame()).toContain("0 assistant turns");
  });
});
