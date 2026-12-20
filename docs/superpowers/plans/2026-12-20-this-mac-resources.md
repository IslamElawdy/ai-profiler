# This Mac: Totals and Programs Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A "This Mac" card with RAM/CPU/GPU rings on the home page, and a Programs window listing every readable program grouped by app.

**Architecture:** The core gets pure functions for the totals (memory formula, CPU ticks → percent, GPU utilization, pressure level) with thin system readers, and a `ProgramSampler` that measures every readable process and groups them by outermost `.app` bundle or by name. The app gets a `SystemMonitor` that samples every 2 s only while the card or the window is watching, a `ThisMacCard` view, and a `ProgramsView` table.

**Tech Stack:** Swift 6, SwiftUI (`Table`, `searchable`), Swift Testing, Darwin (`host_statistics64`, `host_statistics`, `sysctl`), IOKit.

**Spec:** `docs/superpowers/specs/2026-12-20-this-mac-resources-design.md`

## Global Constraints

- Memory used = (internal − purgeable + wired + compressor pages) × page size; total = `hw.memsize`. Text "9.1 / 16 GB": used with one decimal, total rounded, both in GiB.
- CPU total 0–100, whole Mac, one decimal; nil on the first sample or when ticks went backwards.
- GPU total: IOAccelerator `PerformanceStatistics["Device Utilization %"]`, clamped 0–100; nil when absent.
- Pressure: 1 normal, 2 warning, 4 critical; anything else → normal.
- Program grouping: outermost `.app` in the executable path → name = bundle file name without `.app`, key = bundle path. No `.app` or no path → name = process name, key = `"name:" + name`.
- AI badge: program name (lowercased) is `claude`, `codex` or `chatgpt`.
- Program CPU and GPU: per process over the interval (`ProcessUsageSampler.timeInWindow`), summed per program; nil on the first sample. Default order: memory descending, then name.
- Only processes whose counters are readable are listed; the rest are counted as `unreadable`.
- Sampling every 2 s, only while the card or the Programs window is visible. History: last 30 samples (one minute).
- UI text in English. Setting key `showThisMac` (default true), collapse key `thisMacCollapsed` (default false).
- Commits: Conventional Commits, `git -c core.fileMode=false`, `pnpm verify` before each commit, trailer `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

- A pid reused between samples (new process, same pid) must not get the old process's CPU as a spike.
- A path with nested `.app` bundles (Chrome helpers, Xcode tools) groups under the outermost app.
- A process that exits between reading the table and reading its counters is skipped, not counted as zero.
- The CPU tick counters going backwards (wrap, sleep) give nil, not a huge percent.
- The card's AI share must count only live sessions, never ended ones.

---

### Task 1: Totals in the core

**Files:**
- Create: `macos/Sources/ProfilerBarCore/SystemTotals.swift`
- Modify: `macos/Sources/ProfilerBarCore/GPUTime.swift`
- Test: `macos/Tests/ProfilerBarCoreTests/SystemTotalsTests.swift`

**Interfaces:**
- Produces:
  - `public enum MemoryPressure: Sendable { case normal, warning, critical; init(level: Int32) }`
  - `public struct MemoryTotals: Equatable, Sendable { usedBytes, totalBytes: UInt64; fraction: Double; static func make(pageSize:internalPages:purgeablePages:wiredPages:compressorPages:totalBytes:) -> MemoryTotals; var text: String }`
  - `public struct CPUTicks: Equatable, Sendable { user, system, idle, nice: UInt64; static func busyPercent(from: CPUTicks, to: CPUTicks) -> Double? }`
  - `GPUTime.deviceUtilization(statistics: [String: Any]) -> Double?`, `GPUTime.utilization() -> Double?`
  - `public enum SystemTotalsReader { static func memory() -> MemoryTotals?; static func pressure() -> MemoryPressure; static func cpuTicks() -> CPUTicks? }`
  - `public struct RecentValues: Equatable, Sendable { init(capacity: Int); private(set) var values: [Double]; mutating func append(_: Double) }`

- [ ] **Step 1: Write the failing tests**: `memoryUsedFollowsActivityMonitor` (page 16384, internal 400_000, purgeable 20_000, wired 150_000, compressor 50_000, total 17_179_869_184 → used (580_000 × 16384), text "8.9 / 16 GB"); `cpuBusyIsTheShareOfTicksNotIdle` (+30 user +10 system +60 idle → 40.0); `cpuGoingBackwardsIsUnknown`; `noTicksElapsedIsUnknown`; `pressureLevels` (1/2/4/99 → normal/warning/critical/normal); `gpuUtilizationReadsDeviceUtilization` (`["Device Utilization %": 37]` → 37, 140 → 100, missing → nil); `recentValuesKeepTheLastN` (capacity 3, append 1…5 → [3,4,5]); `readersReturnValuesOnThisMac` (memory total == `hw.memsize`, used ≤ total; two `cpuTicks()` a tick apart).
- [ ] **Step 2: Run `pnpm macos:test`**, Expected: compile errors for the missing types.
- [ ] **Step 3: Implement** in `SystemTotals.swift` and `GPUTime.swift` (`host_statistics64(HOST_VM_INFO64)`, `host_statistics(HOST_CPU_LOAD_INFO)`, `sysctlbyname("kern.memorystatus_vm_pressure_level")`, IOAccelerator `PerformanceStatistics`).
- [ ] **Step 4: Run `pnpm macos:test`**, Expected: all pass.
- [ ] **Step 5: Commit** `feat(macos): read the Mac's memory, CPU and GPU totals`.

### Task 2: Programs grouped by app

**Files:**
- Create: `macos/Sources/ProfilerBarCore/Programs.swift`
- Test: `macos/Tests/ProfilerBarCoreTests/ProgramsTests.swift`

**Interfaces:**
- Consumes: `ProcessEntry`, `ProcessCounters`, `ProcessUsageSampler.timeInWindow`, `SystemProcesses.table()/counters(pid:gpuNs:)`, `GPUTime.byProcess()`.
- Produces:
  - `public struct ProgramUsage: Identifiable, Equatable, Sendable { id: String; name: String; bundlePath: String?; count: Int; cpuPct: Double?; memoryMb: Int; gpuPct: Double?; isAITool: Bool }`
  - `public struct ProgramList: Equatable, Sendable { programs: [ProgramUsage]; unreadable: Int; func filtered(_ query: String) -> [ProgramUsage] }`
  - `public enum ProgramGrouping { static func program(path: String?, name: String) -> (id: String, name: String, bundlePath: String?); static func isAITool(_ name: String) -> Bool }`
  - `public struct ProgramSampler: Sendable { mutating func sample(table: [ProcessEntry], at: Date, counters: (Int32) -> ProcessCounters?, path: (Int32) -> String?) -> ProgramList }`
  - `SystemProcesses.path(pid:) -> String?`

- [ ] **Step 1: Write the failing tests**: `anAppsHelpersGroupUnderTheOutermostApp` (Chrome helper path → "Google Chrome", "/Applications/Google Chrome.app"); `aToolOutsideAnAppGroupsByName` ("/opt/homebrew/bin/node" → "node", id "name:node"); `noPathGroupsByName`; `aiToolsAreRecognized` (Claude, codex, ChatGPT yes; Chrome no); `theSamplerGroupsAndAddsUp` (two Chrome helpers + one node: count, memory summed, sorted by memory desc, first sample CPU nil); `cpuIsTheDifferenceOverTheInterval` (second sample 1 s later, +500 ms CPU → 50.0); `aReusedPidStartsFresh` (same pid, later start, started before window → CPU 0, not its lifetime); `unreadableProcessesAreCountedNotListed`; `filterMatchesNameIgnoringCase`; `zombiesAreSkipped`.
- [ ] **Step 2: Run `pnpm macos:test`**, Expected: compile errors.
- [ ] **Step 3: Implement** `Programs.swift`, `SystemProcesses.path(pid:)` via `proc_pidpath`.
- [ ] **Step 4: Run `pnpm macos:test`**, Expected: all pass.
- [ ] **Step 5: Commit** `feat(macos): measure every program, grouped by app`.

### Task 3: The card and the window

**Files:**
- Create: `macos/Sources/AIProfilerBar/Services/SystemMonitor.swift`, `macos/Sources/AIProfilerBar/Popover/ThisMacCard.swift`, `macos/Sources/AIProfilerBar/Popover/ProgramsView.swift`
- Modify: `App.swift` (Window "Programs", id "programs"), `LiveStore.swift` (`openProgramsWindow()`), `PopoverView.swift` (card under the header, layout key), `AppSettings.swift` (`showThisMac` key + default), `SettingsView.swift` (toggle "Show This Mac on the home page" in General), `PreviewRenderer.swift` (`--programs` renders the window).

**Interfaces:**
- Consumes: Task 1 and Task 2 types.
- Produces: `@MainActor @Observable final class SystemMonitor { static let shared; private(set) var memory: MemoryTotals?; pressure: MemoryPressure; cpuPct: Double?; gpuPct: Double?; cpuHistory, memoryHistory, gpuHistory: RecentValues; programs: ProgramList?; func beginWatching(programs: Bool); func endWatching(programs: Bool) }`.

- [ ] **Step 1:** `SystemMonitor`: a 2 s timer while any watcher; totals always, programs only while the window watches; first tick immediately.
- [ ] **Step 2:** `ThisMacCard`: collapsible title "THIS MAC"; three rings (RAM colored by pressure, CPU, GPU) with value and label, sparkline under each; line "AI sessions <memory>" from live sessions' `rssMb`; tap opens Programs; accessibility label per ring ("Memory 9.1 of 16 GB, pressure normal").
- [ ] **Step 3:** `ProgramsView`: `Table` with Program (icon, name, ×count, AI badge), CPU (CPU scale setting), Memory, GPU; sortable columns, default memory descending; `.searchable`; footer "N system services are in the totals only."
- [ ] **Step 4:** Wire window, setting, popover; build with `swift build --product AIProfilerBar`, Expected: no errors; render the popover and the Programs window to PNG and look at both.
- [ ] **Step 5:** `pnpm verify` and `pnpm macos:test`, commit `feat(macos): show the Mac's totals and every program`.

### Task 4: Live check

- [ ] Build the bundle, run it beside the installed app, compare the card against `memory_pressure`/`vm_stat`, `top -l 2` CPU and ioreg GPU; check the window sorts, filters, groups Chrome; measure one sample's cost.
