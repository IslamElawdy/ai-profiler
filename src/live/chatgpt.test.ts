import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, it } from "vitest";
import { LiveCollector } from "./collector.js";

it("merges only fresh timing measurements and keeps estimates separate from reported usage", async () => {
  const dir = mkdtempSync(join(tmpdir(), "ai-profiler-chatgpt-"));
  try {
    let now = Date.now();
    const chatGPTPath = join(dir, "chatgpt.json");
    const collector = new LiveCollector({
      now: () => now,
      projectsDir: dir,
      registryDir: join(dir, "registry"),
      sampleProcs: async () => new Map(),
      hooksInstalled: () => false,
      chatGPTPath,
    });
    const row = {
      id: "chatgpt-01912345-1111-2222-3333-444444444444",
      client: "Safari",
      startedAt: now - 4000,
      changedAt: now - 1000,
      state: "busy",
      durationsMs: [2000],
      interrupted: 0,
    };
    expect((await collector.collect()).sessions).toEqual([]);
    writeFileSync(chatGPTPath, JSON.stringify([row, row, { ...row, id: "invalid" }]));
    const snapshot = await collector.collect();
    expect(snapshot.today).toMatchObject({
      sessions: 1,
      tokens: 0,
      costUsd: null,
      estimate: { tokens: 275 },
    });
    expect(snapshot.today.estimate?.costUsd).toBeCloseTo(0.00115, 9);
    expect(snapshot.sessions[0]?.estimate).toMatchObject({ input: 200, output: 75, basis: "duration" });
    expect(snapshot.sessions[0]).toMatchObject({
      source: "chatgpt",
      state: "busy",
      pid: null,
      transcriptPath: null,
      chatgpt: { client: "Safari", durationsMs: [2000] },
    });
    await expect(collector.profileFor(row.id)).rejects.toThrow("timing only");
    writeFileSync(chatGPTPath, JSON.stringify([{ ...row, state: "idle", durationsMs: [2000, 1000] }]));
    expect((await collector.collect()).sessions[0]?.state).toBe("idle");
    now += 20000;
    expect((await collector.collect()).sessions).toEqual([]);
    writeFileSync(chatGPTPath, "[");
    expect((await collector.collect()).sessions).toEqual([]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
