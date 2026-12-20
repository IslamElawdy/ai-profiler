# Codex Process Metrics Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Measure CPU, memory and GPU of Codex sessions through the `codex` process that holds their session file open.

**Architecture:** The app resolves a "measured pid" per session (Claude Code: its registry pid; Codex: the holder of its rollout file), samples those trees with the existing `ProcessUsageSampler`, and the menu bar totals count each process once. Pure logic in ProfilerBarCore; the system read is a thin kernel call.

**Tech Stack:** Swift (ProfilerBarCore, AIProfilerBar), Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-20-codex-process-metrics-design.md`

## Global Constraints

- `pid` stays the process controls act on; Codex sessions keep `pid == nil`. Measurement uses `measuredPid` only.
- Match a session to an open file by file name (`URL.lastPathComponent` of `transcriptPath`).
- Processes are "codex" by their `p_comm` name `codex`.
- Labels: "CPU (AI sessions)", "Memory (AI sessions)", "GPU (AI sessions)".
- Repo rules: `pnpm verify` before every commit; Conventional Commits; commit with `git -c core.fileMode=false`; trailer `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

- A Codex session file held by two processes (should not happen): the lowest pid wins, deterministically (Task 1).
- A Codex session without `transcriptPath`: unmeasured, state unchanged (Task 1).
- An ended Claude Code session is never upgraded to idle; only Codex is (Task 1).
- A `codex` process whose files cannot be read (another user): skipped, no crash (Task 2, by reading).
- The release/end buttons never appear for Codex rows (Task 2, `pid` stays nil).

---

### Task 1: Resolve measured processes in the core

**Files:**
- Create: `macos/Sources/ProfilerBarCore/SessionProcesses.swift`
- Modify: `macos/Sources/ProfilerBarCore/Protocol.swift`, `ProcessUsage.swift` (`withUsage` keyed by `measuredPid`; `ProcessEntry.name`), `MenuBarMetrics.swift` (totals once per `measuredPid`; labels)
- Test: `macos/Tests/ProfilerBarCoreTests/SessionProcessesTests.swift`, `MenuBarMetricsTests.swift`

**Interfaces:**
- Produces:
  - `ProcessEntry.name: String` (`init(pid:ppid:startedAt:name: String = "")`).
  - `LiveSession`: `public internal(set) var measuredPid: Int32?`, `public internal(set) var sharesProcess: Bool?`, and `state` becomes `public internal(set) var`.
  - `extension LiveSnapshot { func withProcesses(holders: [String: Int32]) -> LiveSnapshot }` — `holders` maps a session file name to the pid holding it. Claude Code live sessions get `measuredPid = pid`; Codex sessions whose file name is in `holders` get that pid and, if `ended`, become `idle`; `sharesProcess` is true for every session whose `measuredPid` another session also has.
  - `enum SessionProcesses { static func holders(openFiles: [Int32: [String]]) -> [String: Int32] }` — file name → lowest pid, only names starting `rollout-` and ending `.jsonl`.
  - `withUsage` reads `usage[measuredPid]`.
  - `MenuBarText` totals: each `measuredPid` counted once (plus the nested-session rule).

- [ ] **Step 1: Failing tests** — `codexSessionGetsTheProcessHoldingItsFile`, `openCodexSessionIsIdle`, `endedClaudeSessionStaysEnded`, `codexWithoutFileIsUnmeasured`, `sessionsOnOneProcessAreShared`, `holdersPickTheLowestPidAndOnlyRollouts`, `usageFollowsTheMeasuredPid`, and in MenuBarMetricsTests `countsASharedProcessOnceInTheTotals` (two Codex sessions on pid 500 with CPU 40 each + one Claude session CPU 10 → "CPU 50%").
- [ ] **Step 2: Run** `pnpm macos:test` — Expected: compile errors for the new names.
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run** `pnpm macos:test` — Expected: all pass.
- [ ] **Step 5: Commit** `feat(macos): find the process behind each Codex session`

### Task 2: Read open Codex files and wire it into the app

**Files:**
- Modify: `macos/Sources/ProfilerBarCore/ProcessUsage.swift` (`SystemProcesses.table()` fills `name` from `p_comm`; new `SystemProcesses.openFiles(pid:) -> [String]`)
- Modify: `macos/Sources/AIProfilerBar/Services/LiveStore.swift` (`measured()`: one table read; open files of `codex` processes → `SessionProcesses.holders` → `withProcesses` → roots = live sessions' `measuredPid` → sample → `withUsage`)
- Modify: `macos/Sources/AIProfilerBar/Popover/SessionRow.swift` (append ` · shared` after CPU/memory when `sharesProcess == true`)
- Modify: `README.md` (process-registry sentence and the menu bar sentence: Codex measured through its `codex` process; controls Claude Code only)

- [ ] **Step 1:** Make the changes.
- [ ] **Step 2:** `pnpm macos:test` passes; `cd macos && swift build --product AIProfilerBar` succeeds.
- [ ] **Step 3: Check on this Mac:** a throwaway program from the Core sources prints, for the open Codex session, the holder pid (63837 today) and a TreeUsage with memory > 0.
- [ ] **Step 4:** `pnpm verify`, then commit `feat(macos): measure Codex sessions through their codex process`.
