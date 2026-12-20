# List open Codex chats from earlier days

## Intent

A Codex chat that is open in the client but was last written before today was
missing from the app entirely: the collector only tracks Codex session files
changed since midnight. The app already knows which files a `codex` process
holds open (see the Codex process metrics design), so it tells the collector.

## Approaches

1. **The app reports open files (chosen):** a new stdin command
   `{"cmd":"codex-open","files":["rollout-….jsonl"]}`. Exact, no extra cost.
2. **The collector reads several days back:** arbitrary cutoff, more file reads.
3. **The collector runs `lsof`:** a slow external tool on every tick.

## Decisions

- File names only. The collector matches them during its own walk of the
  Codex sessions folder and never opens a path it was sent; anything not
  shaped `rollout-….jsonl` is dropped while parsing.
- An open chat is listed like a Claude Code session running since yesterday:
  `tokensToday` stays today's tokens; it counts in `today.sessions`.
- The app reports when the set of open files changes, and again after the
  collector restarts. A closed file drops the chat under the usual rule.
