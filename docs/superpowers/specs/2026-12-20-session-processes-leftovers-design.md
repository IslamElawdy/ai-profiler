# Processes per session and leftover processes — design

## Intent

The user saw a session at almost 400% CPU and had to ask why. They want to
see which processes make up a session's CPU and memory, and to find
processes a session started that kept running after the session or the
command that started them had finished (dev servers, headless Chrome, test
runners), so they can end them.

## What the app knows

- On every update the app walks each live session's process tree (pid,
  parent, start time, short name) and measures CPU and memory per process
  before summing them.
- Once a process loses its parent, macOS hands it to launchd (pid 1) and
  nothing links it to the session any more. The app can only recognise a
  leftover it saw inside a session tree earlier, so only while it runs.
- The Codex background service is long-lived on purpose and must never be
  called a leftover. It is a session's measured process, not a child.
- The app already ends session processes safely: SIGTERM, a 5 s grace, then
  SIGKILL, re-checking the start time so a reused pid is never hit.

## Approaches

1. **Remember what was seen in a session, flag it once it is cut off from
   that session's process (picked).** Precise, needs only the process table
   the app already reads.
2. Flag every process of the user under launchd with a dev-tool name: finds
   leftovers from before the app started, but would flag apps, agents and
   the Codex service; guesswork by name.
3. Ask the shell/terminal for job lists: not available for desktop and
   editor sessions.

## Design (approved)

- **Session window, new "Processes" tab:** the session's processes grouped
  by name, sorted by CPU, e.g. `Chrome Headless ×21 · 310% · 2.1 GB`,
  `node ×3 · 60% · 400 MB`. Updates on every refresh; CPU in the Count CPU
  scale.
- **Popover:** when there are leftovers, a section at the bottom, e.g.
  `Leftover processes · 3 · 1.2 GB`. Opening it lists each leftover: name,
  which session started it, how long it has run, CPU and memory, with an
  **End** button, plus **End all**; each asks for confirmation. Nothing is
  ended automatically.
- **A leftover** is a process the app saw inside a session's tree, which is
  now no longer below that session's process, has kept running for more
  than a minute since, and is not inside any live session's tree.
- **Never a leftover:** a session's own (measured) process, the Codex
  service, another user's process.
- The app forgets leftovers when it restarts.

## Builder's calls

- "No longer below that session's process": the session's measured process
  is not among the process's ancestors any more, because it exited or the
  process was handed to launchd. A child still below a running Codex
  service stays its child, not a leftover.
- A leftover whose parent is also a leftover is folded into its parent's
  entry; the entry's CPU and memory are its whole tree (Chrome with its
  helpers is one entry).
- Ending a leftover signals its whole tree, top first, each process checked
  by start time, SIGKILL for survivors after 5 s.
- The popover section is collapsed by default and shows count and memory in
  its title; the list sits under it like "Earlier today".
- Processes are compared by pid and start time everywhere, so a reused pid
  is a new process.
