# Configurable Menu Bar Metrics Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the menu bar item show any combination of working sessions, today's tokens, today's cost, and the CPU, memory and GPU of the AI sessions, chosen with checkboxes in Settings.

**Architecture:** The text and the stored selection live in ProfilerBarCore as pure, unit-tested functions; the app target only reads settings, samples the GPU through IOKit and draws. CPU and memory sum the per-session figures the app already measures (`ProcessUsageSampler`, 0.4.1).

**Tech Stack:** Swift 6 toolchain (language mode 5), SwiftUI, IOKit, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-20-menu-bar-metrics-design.md`

## Global Constraints

- Fixed order: sessions, tokens, cost, CPU, memory, GPU; joined with ` · `.
- CPU: 100% is one core (can exceed 100%), prefix `CPU `, whole percent: `CPU 146%`.
- Memory: below 1 GB `850 MB`; from 1 GB one decimal below 10 GB `3.1 GB`; from 10 GB whole `12 GB` (1 GB = 1024 MB, the unit of `rssMb`).
- GPU: GPU time of the AI sessions' process trees per interval, prefix `GPU `: `GPU 12%`.
- CPU, memory and GPU sum only live sessions (`state.isLive`); none with a figure: the value is left out, never shown as 0.
- Cost: shown only when the popover shows it (`today.costUsd != nil` or an estimate cost > 0), same figure and `≈` rule.
- No box checked: icon only. Default and migration: `tokensAndCount` → sessions + tokens, `tokens` → tokens, `count` → sessions, `iconOnly` → none; missing or unknown → sessions + tokens.
- Settings labels: "Working sessions", "Today's tokens", "Today's cost", "CPU (Claude Code sessions)", "Memory (Claude Code sessions)", "GPU (Claude Code sessions)" (renamed from "(AI sessions)" after the final review: Codex sessions have no pid, so they are not measured).
- Repo rules: `pnpm verify` before every commit; Conventional Commits in English; commit with `git -c core.fileMode=false` (exFAT drive: file modes are noise); end messages with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

- The collector has not sent a snapshot yet: icon only, no crash (pinned in Task 1).
- Live sessions on their first sample (`cpuPct == nil`) or only ended sessions: CPU and memory left out, not `CPU 0%` (Task 1).
- A stored selection from another version with an unknown id, or an empty string: unknown ids ignored, empty means icon only (Task 1).
- No GPU client or no `AppUsage` (Intel, a VM): the process counts 0 GPU time (Task 2).
- GPU box unchecked: no IOKit GPU reading at all, and checking it causes no jump (Tasks 2 and 3).

---

### Task 1: Menu bar text and selection in ProfilerBarCore

**Files:**
- Create: `macos/Sources/ProfilerBarCore/MenuBarMetrics.swift`
- Modify: `macos/Sources/ProfilerBarCore/Format.swift` (add `memory(mb:)`)
- Test: `macos/Tests/ProfilerBarCoreTests/MenuBarMetricsTests.swift`

**Interfaces:**
- Produces:
  - `public enum MenuBarMetric: String, CaseIterable, Identifiable, Sendable { case sessions, tokens, cost, cpu, memory, gpu }` with `public var label: String` (Settings labels above). `allCases` order is the display order.
  - `public enum MenuBarSelection` with `static let `default`: Set<MenuBarMetric>` (sessions + tokens), `static func decode(_ raw: String) -> Set<MenuBarMetric>`, `static func encode(_ metrics: Set<MenuBarMetric>) -> String` (ids in display order, comma-separated), `static func migrated(fromLegacyStyle raw: String?) -> Set<MenuBarMetric>`.
  - `public enum MenuBarText { static func make(snapshot: LiveSnapshot?, metrics: Set<MenuBarMetric>, gpuPct: Double?) -> String? }` — nil when nothing is to be shown.
  - `Format.memory(mb: Int) -> String`.

- [ ] **Step 1: Write the failing tests**

Build snapshots by decoding a JSON line as `ProcessUsageTests.swift` does, then set `cpuPct` / `rssMb` (internal setters, `@testable import`). Tests and assertions:

```swift
@Test func showsTheCheckedValuesInFixedOrder() // sessions busy+waiting = 2, tokens 1_234_567, cost 0.5,
    // live CPU 100 + 46, memory 2048 + 1127, gpu 12.4, all six checked:
    // == "2 · 1.2M · $0.50 · CPU 146% · 3.1 GB · GPU 12%"
@Test func nothingCheckedIsIconOnly()            // metrics [] → nil
@Test func noSnapshotIsIconOnly()                // snapshot nil, all checked → nil
@Test func leavesOutCpuAndMemoryWithoutLiveFigures() // one live session cpuPct nil rssMb nil, one ended
    // session cpuPct 50 rssMb 900, metrics [.cpu, .memory] → nil
@Test func sumsOnlyTheSessionsThatHaveAFigure()  // live cpu 30 + live cpu nil → "CPU 30%"
@Test func leavesOutCostThePopoverWouldNotShow() // costUsd null, no estimate, [.cost] → nil
@Test func leavesOutAnUnreadableGpu()            // [.gpu], gpuPct nil → nil
@Test func formatsMemory()  // 850 → "850 MB", 1024 → "1.0 GB", 3174 → "3.1 GB", 12_288 → "12 GB"
@Test func roundTripsTheSelection() // decode(encode([.gpu, .sessions])) == [.gpu, .sessions];
    // encode([.gpu, .sessions]) == "sessions,gpu"; decode("sessions,future") == [.sessions]; decode("") == []
@Test func migratesTheOldSingleChoice() // "tokensAndCount" → [.sessions, .tokens], "tokens" → [.tokens],
    // "count" → [.sessions], "iconOnly" → [], nil → default, "garbage" → default
```

- [ ] **Step 2: Run to verify they fail**

Run: `pnpm macos:test` (from the repo root)
Expected: compile errors, `cannot find 'MenuBarText' in scope` and the like.

- [ ] **Step 3: Implement** the interfaces above. Sessions keep today's rule from `MenuBarItem.text` in `App.swift`: busy + waiting, left out when 0. Tokens use `today.tokenLabel`. Cost reuses the popover's rule (`PopoverView.swift` line ~54).

- [ ] **Step 4: Run to verify they pass**

Run: `pnpm macos:test` — Expected: all tests pass (52 existing + the new ones).

- [ ] **Step 5: Commit** `feat(macos): build a configurable menu bar text in the core`

---

### Task 2: GPU time of the AI sessions

> Revised after Task 1: GPU counts the AI sessions' process trees, not the whole Mac (see the spec's Decisions). The first draft of this task read the Mac-wide `Device Utilization %` and was discarded.

**Files:**
- Create: `macos/Sources/ProfilerBarCore/GPUTime.swift`
- Modify: `macos/Sources/ProfilerBarCore/ProcessUsage.swift`, `macos/Sources/ProfilerBarCore/Protocol.swift`, `macos/Sources/ProfilerBarCore/MenuBarMetrics.swift`
- Test: `macos/Tests/ProfilerBarCoreTests/ProcessUsageTests.swift`, `macos/Tests/ProfilerBarCoreTests/MenuBarMetricsTests.swift`

**Interfaces:**
- Produces:
  - `public enum GPUTime { static func pid(fromCreator: String) -> Int32?; static func accumulatedNs(appUsage: [[String: Any]]) -> UInt64; static func byProcess() -> [Int32: UInt64] }` — `byProcess()` walks the children of every `IOAccelerator` and sums per pid.
  - `ProcessCounters.gpuNs: UInt64?` (nil: not read), `init(cpuNs:footprintBytes:gpuNs: UInt64? = nil)`.
  - `TreeUsage.gpuPct: Double?`, `init(cpuPct:memoryMb:gpuPct: Double? = nil)`; nil when no process of the tree had its GPU time read, or on the first sample.
  - `SystemProcesses.counters(pid:gpuNs:)` passes the GPU time through.
  - `LiveSession.gpuPct: Double?` (`public internal(set) var`, never on the wire), set by `withUsage`.
  - `MenuBarText.make(snapshot:metrics:)` — the `gpuPct:` parameter is gone; GPU is the live sessions' sum like CPU, `GPU 12%`. Label `"GPU (AI sessions)"`.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func gpuIsTheGpuTimeUsedBetweenTwoSamples() // two samples 2 s apart; the tree of 100 gains 0.5 s GPU → gpuPct 25.0
@Test func gpuIsUnknownWhenItWasNotRead()        // counters without gpuNs → gpuPct nil, cpu still measured
@Test func gpuStartsCountingWhenItIsFirstRead()  // first interval read without GPU, second with: gpuPct nil, no jump
@Test func readsTheCreatorsPid()                 // "pid 2159, Claude" → 2159; "garbage" → nil
@Test func sumsAProcessesGpuTime()               // [["accumulatedGPUTime": 5], ["accumulatedGPUTime": 7], ["API": "Metal"]] → 12
// MenuBarMetricsTests: sessions carry gpuPct; the fixed-order test expects "… · GPU 12%" from 12.4 summed over live sessions;
// leavesOutAnUnreadableGpu: live sessions without gpuPct → nil.
```

- [ ] **Step 2: Run** `pnpm macos:test` — Expected: compile errors for `GPUTime`, `gpuNs`, `gpuPct`.
- [ ] **Step 3: Implement.** Reuse the CPU window rule for GPU time (rename `cpuNsInWindow` to `timeInWindow`).
- [ ] **Step 4: Run** `pnpm macos:test` — Expected: pass. Then a throwaway `swiftc` program printing `GPUTime.byProcess()` lists the same pids as `ioreg -r -c IOAccelerator -l` user clients with `accumulatedGPUTime`.
- [ ] **Step 5: Commit** `feat(macos): measure the GPU time of AI sessions`

---

### Task 3: Settings, menu bar label and GPU sampling in the app

**Files:**
- Modify: `macos/Sources/AIProfilerBar/App/AppSettings.swift` — `SettingsKey.menuBarMetrics = "menuBarMetrics"`; in `registerDefaults()`, when no value is stored, write `MenuBarSelection.encode(MenuBarSelection.migrated(fromLegacyStyle: UserDefaults.standard.string(forKey: "menuBarStyle")))`.
- Modify: `macos/Sources/AIProfilerBar/Settings/SettingsView.swift` — remove `MenuBarStyle`; in "Menu bar", one `Toggle` per `MenuBarMetric.allCases` bound through the stored string; caption: replace `pick "Icon only"` with `uncheck every value`.
- Modify: `macos/Sources/AIProfilerBar/App/App.swift` — `MenuBarLabel` reads `@AppStorage(SettingsKey.menuBarMetrics)`; `MenuBarItem` gets its text from `MenuBarText.make`; delete `MenuBarItem.text(for:style:)`.
- Modify: `macos/Sources/AIProfilerBar/Services/LiveStore.swift` — in `measured()`, read `GPUTime.byProcess()` only when the stored selection contains `.gpu`, and pass each pid's time (0 when absent) to `SystemProcesses.counters(pid:gpuNs:)`; otherwise pass nil.
- Modify: `macos/Sources/AIProfilerBar/App/PreviewRenderer.swift` — use `MenuBarText.make(snapshot:metrics: MenuBarSelection.default)`.
- Modify: `README.md` — line ~351 `set **Show → Icon only**` → `uncheck every value under **Menu bar** in the app's settings`; one sentence in "Menu bar app (macOS)" listing the six values.

**Interfaces:**
- Consumes: Task 1 (`MenuBarMetric`, `MenuBarSelection`), Task 2 (`GPUTime.byProcess()`, `SystemProcesses.counters(pid:gpuNs:)`, `MenuBarText.make(snapshot:metrics:)`).

- [ ] **Step 1: Make the changes above.**
- [ ] **Step 2: Build and test:** `pnpm macos:test` passes, and `cd macos && swift build --product AIProfilerBar` completes without errors.
- [ ] **Step 3: Check the result visually:** build the app (`pnpm macos:build`, with an official Node ≥ 25.5 first on PATH), run `"macos/build/AI Profiler.app/Contents/MacOS/AIProfilerBar" --render-png <scratch>/menu-bar.png --menu-bar` and look at the image: the item shows today's default (sessions + tokens) unchanged.
- [ ] **Step 4:** `pnpm verify`, then commit `feat(macos): choose what the menu bar shows, including CPU, memory and GPU`.
