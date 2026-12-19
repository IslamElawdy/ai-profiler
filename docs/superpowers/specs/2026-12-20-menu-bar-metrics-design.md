# Configurable menu bar metrics

## Intent

See at a glance how hard the AI sessions are working the Mac, not only how
many tokens they spent: the menu bar item becomes configurable and can show
CPU, memory and GPU alongside the existing figures. Every resource figure
is about the AI tools and their sessions, never the Mac as a whole (the
user's correction during implementation).

## Goals

- In Settings, "Show" becomes a list of checkboxes; the menu bar shows the
  checked values in a fixed order:
  1. Working sessions (busy + waiting), as today
  2. Today's tokens, as today
  3. Today's cost
  4. CPU of the AI sessions
  5. Memory of the AI sessions
  6. GPU of the AI sessions
- Example: `🔥 2 · 1.2M · CPU 146% · 3.1 GB · GPU 12%`.
- No box checked: icon only.

## Non-goals

- Measuring Codex sessions: the collector knows no process for them (no
  pid in their session files), so CPU, memory and GPU cover Claude Code
  sessions only, and the Settings labels say so. Finding Codex's
  processes is a follow-up.

- Mac-wide CPU, memory or GPU: Activity Monitor already shows them, and
  they say nothing about the AI work.
- Reordering the values, or colours and thresholds.

## Anti-goals

- A menu bar item so wide that macOS hides it: values stay terse (no words
  beyond the CPU/GPU prefixes, no decimals below 10 GB).
- Figures that disagree with the popover rows or Activity Monitor.

## Approaches

1. **Sum of the AI sessions** for CPU and memory: what the AI work costs;
   reuses the kernel measurement from 0.4.1 (`ProcessUsageSampler`).
2. **Whole Mac** for everything: total load including browsers and builds;
   duplicates Activity Monitor and says nothing about the AI work.
3. **Mixed:** CPU and memory of the AI sessions, GPU for the whole Mac.
   First chosen because a per-process GPU figure was believed unreadable;
   dropped when the user clarified that everything is about the AI tools,
   and the driver turned out to report GPU time per process.

Chosen: approach 1 for all three resources.

## Decisions

- CPU counts like Activity Monitor's process list and the popover rows:
  100% is one core, so it can exceed 100%.
- Totals sum the live sessions' already measured `cpuPct` / `rssMb`
  (phys_footprint). No live session: CPU and memory are left out rather than
  shown as 0.
- Memory below 1 GB in MB (`850 MB`), from 1 GB in GB with one decimal below
  10 GB (`3.1 GB`, `12 GB`).
- Cost uses the snapshot's today total, the same figure as the popover.
- GPU is measured like CPU: the GPU time each process of a session's tree
  used between two snapshots, divided by the interval; 100% is the GPU busy
  the whole time. The time comes from the GPU driver's user clients
  (IOKit: each IOAccelerator child names its creating pid in
  `IOUserClientCreator` and reports `AppUsage[].accumulatedGPUTime` in ns;
  no admin rights; verified on Apple silicon). Processes without a GPU
  client count 0. A browser a session starts for tests is in its tree and
  counts; the agents themselves mostly read 0%, since their models run in
  the cloud.
- Migration: the old single choice maps to boxes on first launch
  (tokensAndCount → sessions + tokens, tokens → tokens, count → sessions,
  iconOnly → none). The default for a new install is sessions + tokens, as
  today.
- The menu bar text is built in ProfilerBarCore, so it is unit-testable and
  the README screenshot renderer draws the same item.

## Left to the builder

- Storage of the checked set (e.g. one string of item ids in UserDefaults).
- GPU time is read only while the GPU box is checked; when it is not read,
  the figure is unknown (nil), never a jump from 0 when the box is checked.
