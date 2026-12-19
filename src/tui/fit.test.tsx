import { readFileSync } from "node:fs";
import { render } from "ink-testing-library";
import { describe, expect, it } from "vitest";
import { setTerminalSize } from "../../test/helpers/terminal.js";
import type { Profile } from "../artifact/profile.js";
import { App } from "./App.js";
// Every tab, in the CLI's own order (src/cli/index.ts) — App.tsx brings Overview.
import "./tabs/Tools.js";
import "./tabs/Model.js";
import "./tabs/Timeline.js";
import "./tabs/Context.js";
import "./tabs/Hooks.js";
import "./tabs/Subagents.js";

const tick = () => new Promise((resolve) => setTimeout(resolve, 20));

/** The demo session the README screenshots use: resumed, measured with hooks, one subagent. */
function demoProfile(): Profile {
  return JSON.parse(readFileSync(new URL("../../macos/fixtures/demo/profile.json", import.meta.url), "utf8")) as Profile;
}

async function renderAt(profile: Profile, size: { columns: number; rows: number }): Promise<ReturnType<typeof render>> {
  // hooksInstalled false: the timing line shows, the tallest Overview there is.
  const app = render(<App profile={profile} hooksInstalled={false} />);
  setTerminalSize(app.stdout, size);
  // Ink lays out again on "resize" only when it runs interactively (a real
  // terminal); in the test renderer a rerender is what applies the new width.
  app.rerender(<App profile={profile} hooksInstalled={false} />);
  await tick();
  await tick();
  return app;
}

async function showTab(app: ReturnType<typeof render>, digit: string): Promise<string> {
  app.stdin.write(digit);
  await tick();
  await tick();
  return app.lastFrame() ?? "";
}

const TABS = ["Overview", "Tools", "Model", "Timeline", "Context", "Hooks", "Subagents"];

describe("80x24", () => {
  it.each(TABS.map((title, i) => [title, String(i + 1)]))("fits at 80x24: %s", async (_title, digit) => {
    const app = await renderAt(demoProfile(), { columns: 80, rows: 24 });
    const frame = await showTab(app, digit);
    // Ink redraws the whole screen once output reaches the terminal height.
    expect(frame.split("\n").length).toBeLessThanOrEqual(23);
  });

  it("idle note is a single line", async () => {
    const app = await renderAt(demoProfile(), { columns: 80, rows: 24 });
    const frame = app.lastFrame() ?? "";
    expect(frame.split("\n").filter((line) => line.startsWith("Idle:"))).toHaveLength(1);
    // The rest of the sentence is in the info view, not on a second line.
    expect(frame).not.toContain("never someone thinking");
  });
});

describe("terminal height", () => {
  it("lists grow with the terminal", async () => {
    const profile = demoProfile();
    const [first] = profile.tools;
    if (!first) throw new Error("demo profile has no tools");
    profile.tools = Array.from({ length: 40 }, (_, i) => ({ ...first, name: `tool${String(i).padStart(2, "0")}` }));
    const toolRows = (frame: string) => frame.split("\n").filter((line) => /^[> ] tool\d\d/.test(line)).length;

    const small = await renderAt(profile, { columns: 80, rows: 24 });
    const smallFrame = await showTab(small, "2");
    const smallRows = toolRows(smallFrame);
    expect(smallFrame.split("\n").length).toBeLessThanOrEqual(23); // a long list still fits
    const tall = await renderAt(profile, { columns: 80, rows: 60 });
    const tallRows = toolRows(await showTab(tall, "2"));

    expect(smallRows).toBeGreaterThanOrEqual(5);
    expect(tallRows).toBeGreaterThan(smallRows);
    expect(tallRows).toBeGreaterThan(15); // more than the old fixed window
  });
});

/**
 * The demo session is a calm one. A long real session is not: stalled model
 * time (an extra bar row and the `x` key), dozens of tools and prompts, many
 * causes, stalled requests and a pasted prompt. Every screen has to fit it.
 */
function worstCaseProfile(): Profile {
  const profile = demoProfile();
  const [tool] = profile.tools;
  const [gap] = profile.timeline.userGaps;
  const [cause] = profile.modelBreakdown.byCause;
  const [request] = profile.modelBreakdown.requests;
  const [prompt] = profile.prompts;
  if (!tool || !gap || !cause || !request || !prompt) throw new Error("demo profile is missing a section");

  profile.modelBreakdown.suspectMs = 30_000;
  profile.tools = Array.from({ length: 40 }, (_, i) => ({ ...tool, name: `tool${String(i).padStart(2, "0")}` }));
  profile.timeline.userGaps = Array.from({ length: 30 }, (_, i) => ({ ...gap, gapMs: 1000 + i }));
  profile.modelBreakdown.byCause = Array.from({ length: 15 }, (_, i) => ({ ...cause, key: `after Tool${i}` }));
  profile.modelBreakdown.requests = Array.from({ length: 40 }, (_, i) => ({
    ...request,
    key: `req_${i}`,
    index: i,
    suspect: "stalled" as const,
  }));
  prompt.full = `${"Here is the log I am seeing, please look at it carefully. ".repeat(12)}\n${"line\n".repeat(10)}`;
  return profile;
}

const DOWN = "\u001B[B";
const ENTER = "\r";

const WORST_CASE_SCREENS: [string, string[]][] = [
  ["Overview, Model category", []],
  ["Overview, Tools category", [DOWN]],
  ["Overview, You list", [DOWN, DOWN, ENTER]],
  ["Overview, Unaccounted category", [DOWN, DOWN, DOWN]],
  ["Overview, stalled hidden", ["x"]],
  ["Overview, You list with stalled hidden", ["x", DOWN, DOWN, ENTER]],
  ["Model tab, By type", ["3"]],
  ["Model tab, By cause", ["3", "v"]],
  ["Model tab, By model", ["3", "v", "v"]],
  ["Model tab, By effort", ["3", "v", "v", "v"]],
  ["Model tab, Requests", ["3", "v", "v", "v", "v"]],
  ["Timeline, turn with a long prompt", ["4", ENTER]],
];

describe("80x24, a long real session", () => {
  it.each(WORST_CASE_SCREENS)("fits: %s", async (_name, keys) => {
    const app = await renderAt(worstCaseProfile(), { columns: 80, rows: 24 });
    for (const key of keys) {
      app.stdin.write(key);
      await tick();
    }
    await tick();
    const lines = (app.lastFrame() ?? "").split("\n");
    expect(lines.length).toBeLessThanOrEqual(23);
    // The key hint is the last line and stays whole: a wrapped hint is a
    // second line the list heights do not count.
    const last = lines.at(-1) ?? "";
    expect(last).toContain("tabs");
    expect(last).toContain("q quit");
  });

  it("info explains stalled time", async () => {
    const app = await renderAt(worstCaseProfile(), { columns: 80, rows: 24 });
    app.stdin.write("i");
    await tick();
    await tick();
    expect(app.lastFrame()).toContain("produced almost nothing");
  });
});

describe("narrow terminals", () => {
  it("tab bar stays one row at 60 columns", async () => {
    const app = await renderAt(demoProfile(), { columns: 60, rows: 24 });
    const lines = (app.lastFrame() ?? "").split("\n");
    const bar = lines.findIndex((line) => line.startsWith("1 Overview"));
    expect(bar).toBeGreaterThan(-1);
    expect(lines[bar]).toContain("7");
    // The next row is the timing line, not the rest of the bar.
    expect(lines[bar + 1]).toMatch(/^⚠/);
  });
});

