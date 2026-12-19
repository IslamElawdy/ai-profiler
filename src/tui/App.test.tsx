import { render } from "ink-testing-library";
import { createElement } from "react";
import { describe, expect, it, vi } from "vitest";
import type { Profile } from "../artifact/profile.js";
import { App } from "./App.js";
// Registers the Tools, Timeline and Context tabs too, so tests below can
// exercise the arrow-key tab switcher — App.tsx itself only ever imports
// Overview.
import "./tabs/Tools.js";
import "./tabs/Timeline.js";
import "./tabs/Context.js";

const tick = () => new Promise((resolve) => setTimeout(resolve, 20));

function makeProfile(): Profile {
  return {
    schemaVersion: "0.2",
    generatedAt: "2026-01-01T00:00:00.000Z",
    generator: { name: "ai-profiler", version: "0.1.0" },
    session: {
      sessionId: "aaaaaaaa-0000-0000-0000-000000000000",
      transcriptPath: "/tmp/a.jsonl",
      projectPath: "/Users/me/project",
      gitBranch: "main",
      title: undefined,
      startedAt: "2026-01-01T00:00:00.000Z",
      endedAt: "2026-01-01T00:00:10.000Z",
      spanMs: 10_000,
      ccVersions: ["2.1.260"],
      models: ["claude-sonnet-5"],
      turnCount: 4,
      messageCount: 8,
      isSidechain: false,
    },
    timeline: {
      modelMs: 3000,
      toolsMs: 5000,
      userMs: 1000,
      unaccountedMs: 1000,
      spanMs: 10_000,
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
    modelStages: null,
    diagnostics: { skippedLines: 0, unknownRecordTypes: {}, unmatchedToolUses: 0, versionsSeen: [] },
  };
}

function withBash(profile: Profile): Profile {
  profile.tools = [
    {
      name: "Bash",
      kind: "builtin",
      mcpServer: undefined,
      calls: 2,
      totalMs: 1100,
      typicalMs: 1100,
      medianMs: 550,
      p90Ms: 1000,
      maxMs: 1000,
      unfinishedCount: 0,
      pctOfSession: 0.1,
      exactMs: null,
      approvalMs: null,
      bashGroups: [
        { group: "pnpm", calls: 1, totalMs: 1000, medianMs: 1000, maxMs: 1000, unfinishedCount: 0, pctOfBash: 0.9, callIds: ["toolu_pnpm"] },
        { group: "git", calls: 1, totalMs: 100, medianMs: 100, maxMs: 100, unfinishedCount: 0, pctOfBash: 0.1, callIds: ["toolu_git"] },
      ],
      bashCommands: [
        { group: "pnpm test", calls: 1, totalMs: 1000, medianMs: 1000, maxMs: 1000, unfinishedCount: 0, pctOfBash: 0.9, callIds: ["toolu_pnpm"] },
        { group: "git status", calls: 1, totalMs: 100, medianMs: 100, maxMs: 100, unfinishedCount: 0, pctOfBash: 0.1, callIds: ["toolu_git"] },
      ],
      callRefs: [
        { id: "toolu_pnpm", name: "Bash", turnIndex: 0, startedAt: null, durationMs: 1000, inputPreview: '{"command":"pnpm test"}' },
        { id: "toolu_git", name: "Bash", turnIndex: 0, startedAt: null, durationMs: 100, inputPreview: '{"command":"git status"}' },
      ],
    },
  ];
  return profile;
}

const RIGHT = "\u001B[C";
const LEFT = "\u001B[D";
const DOWN = "\u001B[B";
const ESC = "\u001B";

/** The lines above the first separator line: the header. */
function headerLines(frame: string): string[] {
  const lines = frame.split("\n");
  return lines.slice(0, lines.findIndex((line) => line.startsWith("─")));
}

describe("App header", () => {
  it("header is two lines above the separator", () => {
    const { lastFrame } = render(createElement(App, { profile: makeProfile() }));
    const header = headerLines(lastFrame() ?? "");
    expect(header).toHaveLength(2);
    expect(header[0]).toBe("aaaaaaaa-0000-0000-0000-000000000000");
    expect(header[1]?.startsWith("project · 10s · 0 tokens · cost — · ")).toBe(true);
  });

  it("header falls back for missing project and cost", () => {
    const profile = makeProfile();
    profile.session.projectPath = null;
    const { lastFrame } = render(createElement(App, { profile }));
    const header = headerLines(lastFrame() ?? "");
    expect(header[1]?.startsWith("(unknown project) · ")).toBe(true);
    expect(header[1]).toContain("cost —");
    // The long explanation belongs to the info view now.
    expect(header[1]).not.toContain("recorded when the session exits");
  });

  it("tab bar numbers each tab", () => {
    const { lastFrame } = render(createElement(App, { profile: makeProfile() }));
    expect(lastFrame()).toContain("1 Overview  2 Tools  3 Timeline  4 Context");
    expect(lastFrame()).not.toContain("[1/");
  });
});

describe("App timing note", () => {
  it("timing note is one line and only on Overview", async () => {
    const { lastFrame, stdin } = render(createElement(App, { profile: makeProfile(), hooksInstalled: false }));
    expect(lastFrame()).toContain("⚠ Hooks not installed: tool time is derived · run ai-profiler install-hooks");
    expect(lastFrame()?.toLowerCase()).not.toContain("derived, not exact");

    stdin.write(RIGHT);
    await tick();
    expect(lastFrame()).not.toContain("install-hooks");
  });

  it("warns about a missing hook install on a session that was measured", () => {
    const profile = makeProfile();
    profile.timeline.precision = "exact";
    const { lastFrame } = render(createElement(App, { profile, hooksInstalled: false }));
    expect(lastFrame()).toContain("⚠ Hooks no longer installed · run ai-profiler install-hooks for future sessions");
  });

  it("notes a derived session when hooks are installed", () => {
    const { lastFrame } = render(createElement(App, { profile: makeProfile(), hooksInstalled: true }));
    expect(lastFrame()).toContain("ℹ Tool time is derived: this session predates your hook install");
    expect(lastFrame()).not.toContain("install-hooks");
  });

  it("explains timestamp timing for other providers", () => {
    const profile = makeProfile();
    profile.session.provider = "codex";
    const { lastFrame } = render(createElement(App, { profile, hooksInstalled: false }));
    expect(lastFrame()).toContain("ℹ Timing comes from message timestamps; missing token counts show as 0");
  });

  it("says nothing once the session was measured and hooks are installed", () => {
    const profile = makeProfile();
    profile.timeline.precision = "exact";
    const { lastFrame } = render(createElement(App, { profile, hooksInstalled: true }));
    expect(lastFrame()).not.toContain("⚠");
    expect(lastFrame()).not.toContain("ℹ");
  });
});

describe("App info view", () => {
  it("i opens info with the long details", async () => {
    const { lastFrame, stdin } = render(createElement(App, { profile: makeProfile(), hooksInstalled: false }));
    stdin.write("i");
    await tick();
    const frame = lastFrame() ?? "";
    expect(frame).toContain("claude · aaaaaaaa-0000-0000-0000-000000000000");
    expect(frame).toContain("/Users/me/project");
    expect(frame).toContain("Branch");
    expect(frame).toContain("main");
    expect(frame).toContain("cost — (recorded when the session exits)");
    expect(frame).toContain("these are derived");
    expect(frame).toContain("i or Esc close");
  });

  it("i and Esc close info", async () => {
    const { lastFrame, stdin } = render(createElement(App, { profile: makeProfile() }));
    stdin.write("i");
    await tick();
    stdin.write("i");
    await tick();
    expect(lastFrame()).not.toContain("i or Esc close");
    expect(lastFrame()).toContain("Unaccounted");

    stdin.write("i");
    await tick();
    stdin.write(ESC);
    await tick();
    expect(lastFrame()).not.toContain("i or Esc close");
    expect(lastFrame()).toContain("Unaccounted");
  });

  it("info keeps the drilled-in screen", async () => {
    const { lastFrame, stdin } = render(createElement(App, { profile: withBash(makeProfile()) }));
    stdin.write(RIGHT); // Overview -> Tools
    await tick();
    stdin.write("\r"); // drill into Bash
    await tick();
    expect(lastFrame()).toContain("By command");
    expect(lastFrame()).toContain("> pnpm");

    stdin.write("i");
    await tick();
    // None of these may reach the tab behind the info view.
    stdin.write(RIGHT);
    await tick();
    stdin.write(DOWN);
    await tick();
    stdin.write(ESC); // closes the info view, not the drilled-in screen
    await tick();

    const frame = lastFrame() ?? "";
    expect(frame).not.toContain("i or Esc close");
    expect(frame).toContain("By command");
    expect(frame).toContain("> pnpm");
  });
});

describe("App", () => {
  it("quits on 'q'", async () => {
    const onQuit = vi.fn();
    const { stdin } = render(createElement(App, { profile: makeProfile(), onQuit }));
    stdin.write("q");
    await tick();
    expect(onQuit).toHaveBeenCalled();
  });

  it("switches tabs with ←→ instead of Tab", async () => {
    const { lastFrame, stdin } = render(createElement(App, { profile: makeProfile() }));
    expect(lastFrame()).toContain("Unaccounted");

    stdin.write("\t"); // Tab must not switch tabs
    await tick();
    expect(lastFrame()).toContain("Unaccounted");

    stdin.write(RIGHT);
    await tick();
    expect(lastFrame()).toContain("Tools —");

    stdin.write(LEFT);
    await tick();
    expect(lastFrame()).toContain("Unaccounted");
  });

  it("keeps ←→ on the tab strip even from a drilled-into screen, which toggles its own views with 'v'", async () => {
    const { lastFrame, stdin } = render(createElement(App, { profile: withBash(makeProfile()) }));
    stdin.write(RIGHT); // Overview -> Tools
    await tick();
    stdin.write("\r"); // drill into the Bash row
    await tick();
    expect(lastFrame()).toContain("By command"); // inside ToolDetailScreen

    stdin.write("v"); // the screen's own view toggle, twice: By recipe -> By command -> Calls
    await tick();
    stdin.write("v");
    await tick();
    expect(lastFrame()).toContain("pnpm test"); // switched to the Calls view

    stdin.write(RIGHT); // the arrows still belong to the tab strip, drilled in or not
    await tick();
    expect(lastFrame()).toContain("Timeline —");
  });
});

describe("App keys", () => {
  it("digit keys jump to a tab", async () => {
    const { lastFrame, stdin } = render(createElement(App, { profile: makeProfile() }));
    stdin.write("3");
    await tick();
    expect(lastFrame()).toContain("Timeline —");

    stdin.write("4");
    await tick();
    expect(lastFrame()).toContain("Context growth");

    stdin.write("9"); // no ninth tab: nothing happens
    await tick();
    expect(lastFrame()).toContain("Context growth");
  });

  it("filter swallows global keys", async () => {
    const onQuit = vi.fn();
    const { lastFrame, stdin } = render(createElement(App, { profile: withBash(makeProfile()), onQuit }));
    stdin.write(RIGHT); // Tools
    await tick();
    for (const key of ["/", "q", "i", "3"]) {
      stdin.write(key);
      await tick();
    }
    expect(lastFrame()).toContain('filter "qi3"');
    expect(lastFrame()).toContain("Tools —");
    expect(lastFrame()).not.toContain("i or Esc close");
    expect(onQuit).not.toHaveBeenCalled();

    stdin.write(ESC); // ends the filter only
    await tick();
    expect(lastFrame()).toContain("/ filter");
    expect(lastFrame()).toContain("Tools —");
  });

  it("every tab and drilled-in screen ends with the shared key hint", async () => {
    const { lastFrame, stdin } = render(createElement(App, { profile: withBash(makeProfile()) }));
    const lastLine = () => (lastFrame() ?? "").trimEnd().split("\n").at(-1) ?? "";
    for (const digit of ["1", "2", "3", "4"]) {
      stdin.write(digit);
      await tick();
      expect(lastLine()).toMatch(/←→\/1-4 tabs · i info · q quit$/);
    }
    stdin.write("2");
    await tick();
    stdin.write("\r"); // into Bash
    await tick();
    expect(lastLine()).toContain("Esc back · ←→/1-4 tabs · i info · q quit");
  });
});
