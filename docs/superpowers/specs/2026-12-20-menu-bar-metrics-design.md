# Configurable menu bar metrics

## Intent

See at a glance how hard the AI sessions are working the Mac, not only how
many tokens they spent: the menu bar item becomes configurable and can show
CPU, memory and GPU alongside the existing figures.

## Goals

- In Settings, "Show" becomes a list of checkboxes; the menu bar shows the
  checked values in a fixed order:
  1. Working sessions (busy + waiting), as today
  2. Today's tokens, as today
  3. Today's cost
  4. CPU of the AI sessions
  5. Memory of the AI sessions
  6. GPU of the whole Mac
- Example: `🔥 2 · 1.2M · CPU 146% · 3.1 GB · GPU 12%`.
- No box checked: icon only.

## Non-goals

- Mac-wide CPU or memory: Activity Monitor already shows them.
- Per-session GPU: macOS has no clean per-process figure, and the agents run
  their models in the cloud, so it would read ≈ 0%.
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
3. **Mixed (chosen):** CPU and memory as the sum of the AI sessions, GPU for
   the whole Mac, labelled as such in Settings, because it is the only GPU
   figure that is both readable and meaningful.

## Decisions

- CPU counts like Activity Monitor's process list and the popover rows:
  100% is one core, so it can exceed 100%.
- Totals sum the live sessions' already measured `cpuPct` / `rssMb`
  (phys_footprint). No live session: CPU and memory are left out rather than
  shown as 0.
- Memory below 1 GB in MB (`850 MB`), from 1 GB in GB with one decimal below
  10 GB (`3.1 GB`, `12 GB`).
- Cost uses the snapshot's today total, the same figure as the popover.
- GPU is `Device Utilization %` from the IOAccelerator's
  `PerformanceStatistics` (IOKit, no admin rights; verified on Apple silicon),
  sampled with each snapshot. Unreadable: left out.
- Migration: the old single choice maps to boxes on first launch
  (tokensAndCount → sessions + tokens, tokens → tokens, count → sessions,
  iconOnly → none). The default for a new install is sessions + tokens, as
  today.
- The menu bar text is built in ProfilerBarCore, so it is unit-testable and
  the README screenshot renderer draws the same item.

## Left to the builder

- Storage of the checked set (e.g. one string of item ids in UserDefaults).
- Whether GPU sampling runs only while the GPU box is checked (preferred).
