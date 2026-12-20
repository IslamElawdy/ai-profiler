# CPU Cores per Session Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show per session how many cores it keeps busy (popover row) and how its CPU splits between performance and efficiency cores (session window).

**Architecture:** The kernel already reports, per process, the CPU time spent on performance cores (`rusage_info_v6.ri_user_ptime + ri_system_ptime`). The sampler sums it over each session's process tree in the same window as the CPU time; the core library turns it into two label texts; the app shows them.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing, `proc_pid_rusage`.

**Spec:** `docs/superpowers/specs/2026-12-20-session-cpu-cores-design.md`

## Global Constraints

- Row text: `CPU 250% · 2.5 cores · 512 MB`; on "Whole Mac": `CPU 25% · 2.5 cores · 512 MB`. Cores always one decimal, independent of the Count CPU setting.
- Window text: `CPU 250% · P-cores 180% · E-cores 70% · 512 MB`; each part in the Count CPU scale; E-cores = shown total − shown P-cores.
- " · shared" stays last, in both texts.
- No split shown when the P-core time is unknown.
- Menu bar unchanged.
- Commits: Conventional Commits, `git -c core.fileMode=false`, `pnpm verify` before each commit, trailer `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

- A process whose P-core time could not be read (V6 fails, V2 fallback) inside a tree where others have it: the split must disappear for that interval, not undercount P-cores.
- P-core time larger than CPU time after rounding (P ≈ total): E-cores must never show a negative number.
- A pid reused between samples: P-core time follows the same start-time rule as CPU time, so no lifetime spike.
- "Whole Mac" scale with tiny loads: `P-cores 0% · E-cores 0%` is fine; the parts must still add up to the total.
- An idle session: `0.0 cores`, never an empty or missing figure while CPU is shown.

---

### Task 1: Measure performance-core time per session

**Files:**
- Modify: `macos/Sources/ProfilerBarCore/ProcessUsage.swift`
- Modify: `macos/Sources/ProfilerBarCore/Protocol.swift`
- Test: `macos/Tests/ProfilerBarCoreTests/ProcessUsageTests.swift`

**Interfaces:**
- Produces: `ProcessCounters.pCoreNs: UInt64?` (init parameter `pCoreNs: UInt64? = nil`); `TreeUsage.pCorePct: Double?` (init parameter `pCorePct: Double? = nil`); `LiveSession.pCorePct: Double?` (`public internal(set)`), filled by `withUsage`.

- [ ] **Step 1: Write the failing tests** in `ProcessUsageTests.swift`:
  - `performanceCoreTimeIsMeasuredLikeCpuTime`: `twoSessions()` with `pCoreNs` set on every process (100: 4 s, 101: 1 s, 102: 0, 200: 1 s); first sample at 1_000, then 100 +2 s CPU / +1.5 s P, 102 +1 s CPU / +0.5 s P; second sample at 1_002 → `usage[100]?.pCorePct == 100`, `usage[100]?.cpuPct == 150`, `usage[200]?.pCorePct == 0`.
  - `performanceCoreTimeIsUnknownWhenAnyProcessLacksIt`: same, but 101 has `pCoreNs: nil` in both samples → `usage[100]?.pCorePct == nil`, `cpuPct` still 150.
  - `performanceCoreShareReachesTheSession`: `withUsage([100: TreeUsage(cpuPct: 150, memoryMb: 1, pCorePct: 100)])` on a one-session snapshot → `sessions[0].pCorePct == 100`.
- [ ] **Step 2: Run** `pnpm macos:test`. Expected: compile errors for the missing `pCoreNs`/`pCorePct`.
- [ ] **Step 3: Implement.** Counters gain `pCoreNs`; `SystemProcesses.counters(pid:gpuNs:)` reads `RUSAGE_INFO_V6` (P time converted ticks → ns like CPU) and falls back to `RUSAGE_INFO_V2` with `pCoreNs: nil`. The sampler keeps `pCoreNs` in `Seen`, sums it with `timeInWindow` like CPU, and reports `pCorePct` only when every process that counted CPU this interval also had a P-core value (else nil); it is capped at `cpuPct`. `withUsage` copies it.
- [ ] **Step 4: Run** `pnpm macos:test`. Expected: all pass.
- [ ] **Step 5: Commit** `feat(macos): measure each session's time on performance cores`.

### Task 2: Show cores in the row and the P/E split in the session window

**Files:**
- Modify: `macos/Sources/ProfilerBarCore/SessionProcesses.swift`
- Modify: `macos/Sources/AIProfilerBar/Detail/SessionDetailView.swift`
- Modify: `README.md`
- Test: `macos/Tests/ProfilerBarCoreTests/SessionProcessesTests.swift`

**Interfaces:**
- Consumes: `LiveSession.pCorePct`, `cpuPct`, `rssMb`, `sharesProcess`; `CPUScale.percent(_:cores:)`.
- Produces: `usageLabel(cpu:cores:)` gains the core count; new `LiveSession.detailUsageLabel(cpu: CPUScale = .default, cores: Int = CPUScale.cores) -> String?`.

- [ ] **Step 1: Write the failing tests** in `SessionProcessesTests.swift`:
  - Update the existing expectations: `"CPU 12% · 0.1 cores · 512 MB · shared"`, `"CPU 3% · 0.0 cores · 90 MB"`, `"CPU 250% · 2.5 cores · 90 MB"`, `"CPU 25% · 2.5 cores · 90 MB"`.
  - `detailUsageLabelSplitsPerformanceAndEfficiencyCores`: cpu 250, pCore 180, 90 MB → per core `"CPU 250% · P-cores 180% · E-cores 70% · 90 MB"`, whole Mac (10 cores) `"CPU 25% · P-cores 18% · E-cores 7% · 90 MB"`.
  - `detailUsageLabelLeavesTheSplitOutWhenUnknown`: cpu 250, no pCore → `"CPU 250% · 90 MB"`.
  - `detailUsageLabelNeverShowsNegativeEfficiencyCores`: cpu 100.4, pCore 100.6 → `"CPU 100% · P-cores 100% · E-cores 0% · 90 MB"`.
- [ ] **Step 2: Run** `pnpm macos:test`. Expected: failures on the changed texts and the missing `detailUsageLabel`.
- [ ] **Step 3: Implement** both texts in `SessionProcesses.swift` (cores `String(format: "%.1f cores", cpu / 100)`; P shown = rounded scaled P, capped at the shown total; E = shown total − shown P); `SessionDetailView` uses `detailUsageLabel`; README's live-values paragraph says the row shows cores and the window the P/E split.
- [ ] **Step 4: Run** `pnpm macos:test`, `swift build --product AIProfilerBar` in `macos/`, `pnpm verify`. Expected: all pass, app builds.
- [ ] **Step 5: Render check:** build the app (`pnpm macos:build` with the official Node) and render the popover; the row must show cores and memory without cutting memory off. Note what it shows.
- [ ] **Step 6: Commit** `feat(macos): show cores per session and the performance/efficiency split`.
