# This Mac: Totals and Programs — Design

## Intent

The user wants to see at a glance whether the Mac is at its limit and who is
to blame: the AI sessions or other programs. Up to now the app only measured
AI sessions. This adds the whole Mac: RAM, CPU and GPU totals on the home
page, and a window listing every program with what it uses.

## Goals

- A "This Mac" card at the top of the home page (popover and the "AI
  Sessions" window): three rings, RAM "9.1 / 16 GB", CPU "23%", GPU "20%",
  each with a sparkline of the last minute.
- The RAM ring is colored by memory pressure, like Activity Monitor: green
  (normal), yellow (warning), red (critical).
- A line under the rings: "AI sessions 1.4 GB", the memory of the live
  sessions, so the AI share of the total is visible.
- Clicking the card opens a "Programs" window: a table of programs with CPU,
  Memory and GPU, sortable by clicking a column header, filterable by a
  search field, refreshed every 2 seconds.
- Programs are grouped by app: Chrome and its 21 helpers are one row
  ("Google Chrome ×21") with the app's icon. Processes outside an app bundle
  are grouped by name (`node ×14`).
- AI tools (Claude, Codex, ChatGPT) get a badge in the table.
- The card collapses like the other sections, and a setting hides it.

## Non-goals

- No ending or quitting programs: view only.
- No per-process rows; the group is the unit.
- No history beyond the last minute, nothing persisted.

## Anti-goals

- Totals that disagree with Activity Monitor. The totals come from macOS
  directly, never as the sum of the rows.
- Measuring when nobody looks. Sampling runs only while the card or the
  window is visible.

## Constraints

- No admin rights: other users' processes (about 220 system daemons such as
  WindowServer) cannot be read per process. They are left out of the table,
  and a footer says so: "System services are in the totals only." They are
  in the totals.
- RAM used follows Activity Monitor's "Memory Used": app memory (internal
  pages minus purgeable) + wired + compressed. Total is `hw.memsize`.
- CPU total: the share of all cores busy since the last sample, from the
  host's CPU ticks; 100% is the whole Mac. Program CPU uses the existing
  CPU-scale setting, like the sessions.
- GPU total: the accelerator's "Device Utilization %". Program GPU from the
  existing per-process GPU time.
- Memory pressure: `kern.memorystatus_vm_pressure_level` (1 normal, 2
  warning, 4 critical).
- UI text in English, like the rest of the app.

## Approaches

1. **Card on the home page + its own window (chosen).** The card answers "is
   the Mac at its limit", the window answers "who". The home page stays
   about AI sessions, with one compact card on top.
2. Everything in the popover. A list of 300 programs does not fit a 400 pt
   popover, and pushes the sessions out of sight.
3. A tab in the session window. Wrong place: that window is about one
   session.

## Decided by the user

- View only, no ending.
- Card with rings on the home page, the Programs window behind it.

## Left to the builder

- Ring sizes, colors for CPU and GPU, sparkline style.
- Which column the table sorts by first (memory, descending).
