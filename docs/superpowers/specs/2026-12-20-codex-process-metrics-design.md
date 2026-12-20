# Measure Codex sessions

## Intent

CPU, memory and GPU in the menu bar and the popover cover the AI tools'
sessions, and Codex is one of them. Until now only Claude Code sessions were
measured, because the collector knows no process for a Codex session.

## Goals

- A Codex session whose session file (`rollout-….jsonl`) is held open by a
  running `codex` process is measured across that process's tree, exactly
  like a Claude Code session: CPU, memory, GPU.
- Codex rows in the popover show CPU and memory; the menu bar totals include
  Codex.
- The Settings labels return to "CPU (AI sessions)", "Memory (AI sessions)",
  "GPU (AI sessions)", and the README says Codex is measured.

## Non-goals

- Process controls (release, end) for Codex: one `codex` process can serve
  several chats; ending it would end all of them. The found process is used
  for measuring only, never for controls.
- Changes to the collector or the `ai-profiler live` JSON.

## Approaches

1. **The app finds the process (chosen):** list the open files of processes
   named `codex` with `proc_pidinfo(PROC_PIDLISTFDS)` and
   `proc_pidfdinfo(PROC_PIDFDVNODEPATHINFO)`; ~0.2 ms per process, no admin
   rights, no external tool. Fits the app's own kernel measurement (0.4.1).
2. **The collector runs `lsof`:** would also serve CLI consumers, but spawns
   a slow tool every tick, and the collector's `ps` figures are the ones the
   app already replaces.
3. **Guess by working directory and start time:** fragile; rejected.

## Decisions

- **Shared process (user's choice, Option A):** every session on the same
  `codex` process shows that process's figures in its row, marked
  "shared"; the menu bar totals count each process once.
- A session file matches by its file name (the rollout name is unique), so
  differing path spellings (`/Users` vs `/private`…) do not matter.
- **My call:** a Codex session the collector reports as `ended` but whose
  file a running process holds open is treated as `idle` (open in the
  client). Without this its memory would vanish from the totals between
  turns. Notifications are unaffected: busy → idle posts the same
  "finished" as busy → ended.
- `pid` keeps meaning "the process controls may act on" (Claude Code only);
  a separate `measuredPid` is the process measured.

## Verified on this Mac

- The Codex app's `codex app-server` (pid 63837) holds today's rollout file
  open; its tool processes (`node_repl`, `codex-code-mode`) are its
  children.
- `codex` in a terminal is the same program writing the same files; not yet
  checked with one running.
