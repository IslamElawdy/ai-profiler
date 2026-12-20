# Processes per Session and Leftover Processes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show which processes make up each session's CPU and memory, and list processes a session left running so the user can end them.

**Architecture:** The sampler already visits every process of each session tree; it also groups them by name. A new `LeftoverTracker` remembers every process seen below a session's measured process and reports it once it has been cut off from that process for a minute. A second sampler measures the leftovers; `ProcessEnd` ends a leftover's tree safely. The app shows a Processes tab and a popover section.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing, Darwin (`sysctl`, `kill`).

**Spec:** `docs/superpowers/specs/2026-12-20-session-processes-leftovers-design.md`

## Global Constraints

- Group text: `Chrome Headless ×21 · 310% · 2.1 GB`; CPU in the Count CPU scale; memory via `Format.memory(mb:)`.
- Leftover: seen below a session's measured process, that process no longer among its ancestors, cut off for ≥ 60 s, not inside any live session tree, same uid as the app.
- Never a leftover: a live session's measured process, another user's process.
- Processes are identified by pid + start time everywhere.
- Ending: SIGTERM to the whole tree (top first), each checked by start time; SIGKILL survivors after 5 s; only after the user confirms. Nothing automatic.
- Nothing persisted across restarts.
- Commits: Conventional Commits, `git -c core.fileMode=false`, `pnpm verify` before each commit, trailer `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

- A pid reused by a new process after the remembered one exited must not inherit "leftover" status or be signalled.
- A child still below a running Codex service after its chat closed stays a child, never a leftover.
- A leftover that moves back into a live session's tree (adopted by a new shell) stops being listed.
- Ending a tree where a child exits or is replaced between listing and signalling: no stray signal to an unrelated process.
- Session roots nested in another session's tree (`claude` started from a tool) are never remembered as leftovers while live.

---

### Task 1: Group each session's processes by name

**Files:**
- Modify: `macos/Sources/ProfilerBarCore/ProcessUsage.swift`, `macos/Sources/ProfilerBarCore/Protocol.swift`
- Test: `macos/Tests/ProfilerBarCoreTests/ProcessUsageTests.swift`

**Interfaces:**
- Produces: `public struct ProcessGroup: Codable, Equatable, Sendable { name: String; count: Int; cpuPct: Double?; memoryMb: Int }`; `TreeUsage.processes: [ProcessGroup]` (init param, default `[]`), sorted by CPU (nil as 0) desc, then memory desc, then name; `ProcessEntry.uid: uid_t` (init param, default `getuid()`), read from `kp_eproc.e_ucred.cr_uid`; `LiveSession.processes: [ProcessGroup]?` (`public internal(set)`, optional so the wire format is unchanged), filled by `withUsage`.

- [ ] **Step 1: Failing tests**
  - `processesAreGroupedByNameWithTheirCpuAndMemory`: root 100 "claude" (150 MB), children 101 "node" (40 MB), 102 "node" (10 MB); two samples 2 s apart with 100 +2 s CPU, 101 +1 s, 102 +1 s → `processes == [ProcessGroup(name: "claude", count: 1, cpuPct: 100, memoryMb: 150), ProcessGroup(name: "node", count: 2, cpuPct: 100, memoryMb: 50)]` (equal CPU: memory decides).
  - `processesHaveNoCpuOnTheFirstSample`: one sample → every group's `cpuPct == nil`, counts and memory present.
  - `processGroupsReachTheSession`: `withUsage([100: TreeUsage(cpuPct: 1, memoryMb: 1, processes: [g])])` → `sessions[0].processes == [g]`.
- [ ] **Step 2:** `pnpm macos:test` → compile errors.
- [ ] **Step 3:** Implement; the sampler accumulates per name inside the existing tree walk (CPU per process from the same `timeInWindow` result).
- [ ] **Step 4:** `pnpm macos:test` → all pass.
- [ ] **Step 5:** Commit `feat(macos): group each session's processes by name`.

### Task 2: Track leftover processes

**Files:**
- Create: `macos/Sources/ProfilerBarCore/Leftovers.swift`
- Test: `macos/Tests/ProfilerBarCoreTests/LeftoversTests.swift`

**Interfaces:**
- Consumes: `ProcessEntry` (with `uid`).
- Produces:
  - `public struct Leftover: Equatable, Sendable, Identifiable { pid: Int32; startedAt: TimeInterval; name: String; sessionId: String; sessionTitle: String; id: String }` (`id` = "\(pid)-\(startedAt)").
  - `public struct LeftoverTracker: Sendable { init(grace: TimeInterval = 60, ownUid: uid_t = getuid()); mutating func update(table: [ProcessEntry], sessions: [LeftoverTracker.Session], at now: Date) -> [Leftover] }` with `public struct Session { id: String; title: String; root: Int32 }` (live sessions with a measured pid).

- [ ] **Step 1: Failing tests** (helper: table with launchd 1, session root 100 "claude", child 101 "yes", uid = own):
  - `aProcessHandedToLaunchdIsALeftoverAfterAMinute`: update at 0; 101 → ppid 1; at 30 → `[]`; at 61 → one leftover, pid 101, name "yes", session id/title of 100.
  - `aChildStillBelowItsSessionProcessIsNotALeftover`: session no longer passed in, 100 still runs with 101 below it; at 0, 61, 200 → `[]`.
  - `childrenOfAnExitedSessionProcessBecomeLeftovers`: 100 gone, 101 under launchd → leftover after 60 s.
  - `aLeftoverWithChildrenIsOneEntry`: 101 "Chrome" with child 102 "Chrome Helper"; 101 → ppid 1 → after 60 s exactly one leftover, pid 101.
  - `aReusedPidIsNotALeftover`: 101 exits; a new pid 101 with another start time under launchd → never a leftover.
  - `anotherUsersProcessIsNeverALeftover`: 101 with uid 0 → never.
  - `aLeftoverBackInsideALiveSessionIsNoLongerListed`: leftover at 61; at 70 its parent is a live session's child → `[]`.
- [ ] **Step 2:** `pnpm macos:test` → compile errors.
- [ ] **Step 3:** Implement per the spec's builder's calls (remember descendants of each session root except live roots; cut-off clock per remembered process; drop dead/reused; fold children of leftovers).
- [ ] **Step 4:** `pnpm macos:test` → all pass.
- [ ] **Step 5:** Commit `feat(macos): find processes a session left running`.

### Task 3: End a leftover's process tree safely

**Files:**
- Create: `macos/Sources/ProfilerBarCore/ProcessEnd.swift`
- Test: `macos/Tests/ProfilerBarCoreTests/ProcessEndTests.swift`

**Interfaces:**
- Consumes: `SystemProcesses.table()`, `SessionRelease.processStart(pid:)`.
- Produces: `public enum ProcessEnd { static func endTree(pid: Int32, startedAt: TimeInterval, grace: TimeInterval = 5) -> Bool }` — false, and nothing signalled, when `pid` no longer started at `startedAt` (±1 ms). Blocks up to `grace`.

- [ ] **Step 1: Failing tests** (real processes, started with `Process` running `/bin/sh -c "sleep 60 & wait"`):
  - `endTreeEndsTheProcessAndItsChildren`: → true; within 6 s neither the shell nor its `sleep` child is in `SystemProcesses.table()`.
  - `endTreeSignalsNothingWhenTheStartTimeDiffers`: `startedAt` off by 10 s → false; the shell is still running (test then ends it itself).
- [ ] **Step 2:** `pnpm macos:test` → compile error.
- [ ] **Step 3:** Implement: collect the tree from one table read; SIGTERM top first, then descendants, each only if its start time still matches; poll every 100 ms up to `grace`; SIGKILL survivors whose start time still matches.
- [ ] **Step 4:** `pnpm macos:test` → all pass.
- [ ] **Step 5:** Commit `feat(macos): end a leftover process tree safely`.

### Task 4: Processes tab and leftovers in the popover

**Files:**
- Modify: `macos/Sources/AIProfilerBar/Services/LiveStore.swift`, `macos/Sources/AIProfilerBar/Popover/PopoverView.swift`, `macos/Sources/AIProfilerBar/Detail/SessionDetailView.swift`, `macos/Sources/AIProfilerBar/App/Actions.swift`, `README.md`
- Create: `macos/Sources/AIProfilerBar/Detail/ProcessesTab.swift`, `macos/Sources/AIProfilerBar/Popover/LeftoverRow.swift`

**Interfaces:**
- Consumes: Tasks 1–3.
- Produces: `LiveStore.leftovers: [(Leftover, TreeUsage)]` (observable), `LiveStore.end(_ leftovers: [Leftover])`.

- [ ] **Step 1:** `LiveStore.measured()` feeds `LeftoverTracker` (live sessions with a measured pid) and measures the returned leftovers with a second `ProcessUsageSampler`; `end` runs `ProcessEnd.endTree` off the main thread, then refreshes.
- [ ] **Step 2:** Popover: collapsible section "Leftover processes" (collapsed by default, title shows count and total memory) after "Earlier today"; each `LeftoverRow`: name, "from <session>", running time, CPU and memory, **End**; **End all** in the section. Both confirm through an `NSAlert` in `Actions`.
- [ ] **Step 3:** Session window: new tab "Processes" listing `live.processes` as `name ×count · CPU · memory` (CPU in the Count CPU scale, `×1` left out), with a line when nothing is measured yet.
- [ ] **Step 4:** README: the Processes tab and leftover section, and that leftovers are found only while the app runs.
- [ ] **Step 5:** `swift build --product AIProfilerBar`, `pnpm macos:test`, `pnpm verify` → pass. Build the app, render popover and detail; then a live check: start a detached `sleep` from this session, confirm it is listed after a minute, end it through the app, confirm it is gone.
- [ ] **Step 6:** Commit `feat(macos): show processes per session and leftover processes`.
