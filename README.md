<p align="center"><img src="docs/logo.png" width="128" height="128" alt="AI Profiler logo: a flame graph with a spark"></p>

<p align="center">
  <a href="https://github.com/IslamElawdy/ai-profiler/releases"><img src="https://img.shields.io/github/downloads/IslamElawdy/ai-profiler/total?label=downloads&color=0F6E56" alt="Downloads"></a>
  <a href="https://github.com/IslamElawdy/ai-profiler/releases/latest"><img src="https://img.shields.io/github/v/release/IslamElawdy/ai-profiler?filter=macos-*&label=macOS%20app&color=0C447C" alt="Latest macOS app release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20Silicon-555555?logo=apple" alt="macOS 14 or later on Apple Silicon">
  <img src="https://img.shields.io/badge/node-%E2%89%A5%2022-555555?logo=nodedotjs" alt="Node.js 22 or later">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/IslamElawdy/ai-profiler?color=555555" alt="MIT license"></a>
  <a href="https://github.com/IslamElawdy/ai-profiler/stargazers"><img src="https://img.shields.io/github/stars/IslamElawdy/ai-profiler?style=flat&color=EF9F27" alt="GitHub stars"></a>
  <a href="https://github.com/IslamElawdy/ai-profiler/commits/main"><img src="https://img.shields.io/github/last-commit/IslamElawdy/ai-profiler?color=555555" alt="Last commit"></a>
</p>

# ai-profiler

Explore time, tool calls and token usage across AI sessions in a terminal or the [macOS menu bar](#menu-bar-app-macos). Profiling runs locally. No API key is required.

## Download for macOS

**[AI Profiler for Apple Silicon (DMG)](https://github.com/IslamElawdy/ai-profiler/releases/download/macos-0.9.0/AI-Profiler-App-macos-arm64.dmg)** · [Release notes and checksum](https://github.com/IslamElawdy/ai-profiler/releases/tag/macos-0.9.0)

Requires macOS 14 or later on an Apple Silicon Mac. Open the disk image, drag **AI Profiler**
onto **Applications** and launch it from there; its icon appears in the menu bar. The app
brings its own runtime, so no Node.js is needed.

This build is signed ad hoc and not notarized by Apple, so macOS blocks its first launch.
Open **System Settings → Privacy & Security** and choose **Open Anyway**. An Intel build
can be [built locally](#build-locally).

## Supported tools

| Source | How to open it | Available measurements |
| --- | --- | --- |
| Claude Code | Search `~/.claude/projects` by ID or text | Timeline, tools, tokens, subagents, recorded costs and optional hooks |
| Codex | Search `$CODEX_HOME/sessions` (defaults to `~/.codex/sessions`) by rollout UUID or text | Messages, tools, live token estimates, reported usage and estimated API cost |
| ChatGPT and Claude chat | Enable each provider in the Mac menu bar settings | Visible activity, response times, estimated tokens and API costs |
| ChatGPT export | Open an extracted `conversations.json` or a single conversation JSON | Selected branch, turns, models and available timestamps |
| Other tools | Open a JSON or JSONL transcript using the format below | Messages plus any timestamps, usage and tool calls provided |

## Run locally

Use Node.js 22+ and pnpm from the project root.

```sh
pnpm install --frozen-lockfile
pnpm build
node dist/cli/bin.js --help
node dist/cli/bin.js "fix flaky login test"
node dist/cli/bin.js --file ./conversations.json --conversation "Login bug"
node dist/cli/bin.js --file ./chat.jsonl --json --out ./profile.json
```

The packaged commands are `ai-profiler` and `aiprof`. For a local shell shortcut after building, run `alias ai-profiler="node '$PWD/dist/cli/bin.js'"`. For a standalone binary, run `pnpm build:binary` with a Node.js distribution that supports single executable applications (25.5+). The executable is written to `build/binary/`.

### Live chat monitoring on macOS

1. Open **AI Profiler** and choose the gear in its menu bar popover.
2. Under **Live chat monitoring**, enable ChatGPT, Claude or both. Allow **AI Profiler** in **System Settings → Privacy & Security → Accessibility**. If access is missing after a local rebuild, add the latest app again.
3. Keep AI Profiler running. Use the ChatGPT or Claude Mac app, or open `https://chatgpt.com` or `https://claude.ai` in a selected browser tab. The menu shows one row per client. `ai-profiler live` and `live --once` read the same measurements. No archive or browser extension is needed.

The observer samples visible controls roughly once per second. It times the stop button and shows the current interval, latest duration and average of up to 100 intervals per client for this run and local day. A stopped response counts as an observed interval. Losing visibility for more than a few seconds interrupts a measurement. Overlapping windows for one provider in the same browser share a timer. Switching chats, short replies, background tabs, localization or UI changes can lead to missed or partial intervals. Desktop coding sessions can overlap the corresponding Codex or Claude Code log. Disable desktop monitoring when using just the coding client to avoid counting the same activity twice. Safari and the ChatGPT Mac app were checked locally. Chrome, Edge, Brave, Firefox, Arc, Atlas and Vivaldi are recognized when they expose the page origin and controls through Accessibility.

The observer checks page origins and controls locally. It uses the character count of the input field when available, without reading its contents. A random ID, provider, client, state, timings, numeric usage estimates and rate settings go to `~/.ai-profiler/live/chatgpt.json`. The collector ignores snapshots older than 15 seconds. Turning off monitoring clears active measurements for that provider. Use the export importer below for individual message analysis.

### Usage by tool

Open **Usage** at the bottom of the menu bar popover or AI Sessions window. Compare tokens and USD for today, the last seven calendar days including today, and the current month through now. The bars show each tool's share of the column total. Switch between **Tokens** and **Cost** to change the bars. The window refreshes every five seconds by default while open. Change **Auto-scan (s)** here or in **Settings → Usage by tool**. Enter whole seconds and press Return, use the arrows, or enter 0 for manual refresh. The reset button restores five seconds. The interval persists across restarts. It keeps usage records in memory so unchanged session logs only need to be parsed once. Close the window to stop polling and release the cache. Use ⌘R for an immediate update. Run `ai-profiler usage` for the table or `ai-profiler usage --json` for the same report with timestamps in milliseconds.

![Usage by tool with sample data](docs/screenshots/usage.png)

- Local midnight defines each day. Claude Code and Codex read existing session logs, including cached tokens. Usage is assigned to dated requests, so earlier days in a long session stay on those days. Repeated request and response IDs are counted once. If a Claude Code cost checkpoint covers several dates, the breakdown uses each day's share of modeled cost.
- ChatGPT and Claude Chat history begins with live monitoring in this version. Desktop and browser totals are combined per provider. A running response is provisional. Completed responses update local per-run totals in `~/.ai-profiler/usage/chats/` under random IDs. These files contain aggregate timing, token counts, start time and estimation settings. They omit message text and individual response times. Entries older than 35 days are pruned on the next active monitoring day. Turn off monitoring and delete this directory to clear chat history.
- **—** means no data was observed. Totals include available observations only. **≈** marks estimates. API equivalents may differ from actual charges. Manually imported transcripts are excluded from this report.

### Reading live estimates

**≈** marks any amount that includes an estimate. USD figures represent comparable API usage. They do not predict your subscription bill or remaining quota.

- **Codex** needs no extra switch or Accessibility access. Run `ai-profiler live` or open the menu bar app. Between usage reports, the collector estimates one token per four characters of logged messages, tool arguments and results. Time waiting for a tool adds no tokens. Missing context and hidden reasoning can make estimates too low. The first usage record replaces provisional counts for that interval. Mirrored `token_count` events and repeated response IDs are ignored. Reported reasoning is already included in output. Cached input receives the model's discounted rate.
- **Codex pricing** uses the logged model per response, with [GPT-5.3-Codex](https://developers.openai.com/api/docs/models/gpt-5.3-codex) as the reference when the model is missing or unknown. The tooltip and `estimate.models` list reference rates used. The collector applies [OpenAI's standard rates](https://developers.openai.com/api/docs/pricing) and adjusts for long requests above 272,000 input tokens for GPT-5.4, GPT-5.5 and supported GPT-6 models. It excludes tool charges, special service tiers and separate cache write surcharges. Subscription credits can differ from these API comparisons.
- **Claude Code** uses reported usage per request. Any missing input or output count is approximated from newly logged text and tool data at four characters per token. When usage arrives under the same request ID it replaces this approximation. API pricing accounts for cached reads and five-minute or one-hour writes. An unknown Claude model uses Sonnet 4.6 as a reference. A reported total, even zero, takes precedence over estimated cost up to that point.
- **ChatGPT and Claude chat** count visible response time at an assumed 25 output tokens per second. Input is estimated at four characters per token using the last available composer length up to three seconds before generation, or 100 tokens by default. Change these assumptions and the API reference model independently in Settings. Changes recalculate this run's estimates. Active intervals count immediately. Interrupted intervals drop out. Measurements reset at local midnight or on restart.
- **Accuracy** varies with language, waiting time, reasoning, tools and network latency. Chat estimates omit prior context, hidden tokens, attachments, cache reuse and tool fees. Long waits can substantially overstate output. The chat comparison rates use standard short-context [OpenAI pricing](https://developers.openai.com/api/docs/pricing) and [Anthropic pricing](https://platform.claude.com/docs/en/about-claude/pricing). GPT-6.2 Sol and Sonnet 4.6 are comparison defaults. The selected model is not detected from the chat UI.
- **Live JSON** keeps reported `tokens`, `tokensToday` and `costUsd` separate from the optional `estimate` object. Add `estimate.input` and `estimate.output` to the reported session token total and `estimate.costUsd` to the recorded cost. `today.estimate.tokens` covers missing tokens for today. As with recorded costs, the cost summary covers entire listed sessions, which can span midnight. Saved transcript profiles retain their original recorded-only accounting.

![Codex estimates with sample data](docs/screenshots/codex-live.png)

![Live estimates with sample data](docs/screenshots/chatgpt-live.png)

### ChatGPT and other exports

Extract the ChatGPT archive first. Run `ai-profiler --file conversations.json` to see up to ten matches if it contains multiple chats. Select one with `--conversation` and an exact title or ID prefix. The importer follows the parents of `current_node` and ignores hidden messages. JSON exports are parsed in memory.

For other clients use a JSON array, an object containing a `messages` array, or one message per line in a `.jsonl` file. For example, save this as `chat.jsonl`.

```jsonl
{"role":"user","content":"Check the build","timestamp":"2026-01-01T10:00:00Z"}
{"role":"assistant","content":"Build passed","model":"local","timestamp":"2026-01-01T10:00:03Z","usage":{"prompt_tokens":12,"completion_tokens":3}}
```

The importer also accepts OpenAI-style `tool_calls` and `tool` messages with matching `tool_call_id`. Timestamps can be ISO strings or Unix seconds or milliseconds. Without them, elapsed time cannot be measured. A zero token count can mean usage was absent. Message timestamps measure gaps between recorded events and can include network and scheduling delays. Individual response items can appear as separate requests when the log lacks request IDs.

## What it looks like

The demo session the screenshots use, in an 80 × 24 terminal with hooks installed:

```text
Codebase architecture and bug survey
acme-shop · 2m 6s · 697k tokens · $0.50 · Sonnet 5.5
────────────────────────────────────────────────────────────────────────────────
1 Overview  2 Tools  3 Model  4 Timeline  5 Context  6 Hooks  7 Subagents

> Model       ██████████████████████░░░░░░░░ 73% (1m 32s)
  Tools       ░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░ 1.4% (1.7s)
  You         ███████░░░░░░░░░░░░░░░░░░░░░░░ 23% (28s)
  Idle        █░░░░░░░░░░░░░░░░░░░░░░░░░░░░░ 2.4% (3.0s)
  Unaccounted ░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░ 0.1% (97ms)
Idle: 3.0s moved out of You — this transcript was resumed 3 times, and the time…
measured · 16 requests
Output · 8.1k written
  Thinking      █░░░░░░░░░░░░░░░░░░░ 3.9% 321 tokens
  Generating    ███████████████████░ 96% 7.8k tokens
Context read back · 689k over the session, 43k per request
  Cache read    ███████████████████░ 93% 640k tokens
  Cache write   █░░░░░░░░░░░░░░░░░░░ 7.1% 49k tokens
  Fresh input   ░░░░░░░░░░░░░░░░░░░░ 0.0% 34 tokens

↑↓ category · ⏎ Model tab · ←→/1-7 tabs · i info · q quit
```

- **Model**: time the model spent producing responses.
- **Tools**: time from a tool call to its result. Without hooks, this includes any time
  you took to approve the call.
- **You**: time between the last response and your next message.
- **Idle**: time the session sat closed between runs, taken out of **You**.
- **Unaccounted**: gaps that fit none of the above.

`i` opens the session's details: its id, project path, branch, start time, turns and
requests, and how its timing was measured.

## Usage

```sh
ai-profiler <query>            # or `aiprof <query>` after a global install
ai-profiler <query> --json     # write the JSON profile, skip the UI
ai-profiler install-hooks      # measure future Claude Code sessions more precisely
```

`<query>` is either:

- a **session id**: a full UUID, a unique prefix like `3f2a9c1e`, or an `agent-*` subagent
  transcript name. Anything made only of hex digits and dashes is treated as an id.
- **text** from a chat's title or first message, matched across all projects.

If several sessions match, you get a picker. Outside an interactive terminal, the matches are
printed instead so you can rerun with a more specific query.

| Option | |
| --- | --- |
| `--json` | Write the JSON profile and exit without opening the UI |
| `--out <path>` | Where to write the JSON profile |
| `--version`, `--help` | |

## Screens

Seven tabs; `1`–`7` jumps straight to one and `←` `→` steps through them, at any depth. They are the same seven, in the
same order, as the [menu bar app](#menu-bar-app-macos) — the two read the same profile
artifact, so a figure that appears in both is the same number, formatted the same way.

| Tab | What it shows |
| --- | --- |
| Overview | The time split, and what each bucket holds: your prompts and how long each took to write, the unaccounted causes, the heaviest tools, the token mix |
| Tools | Every tool, sortable and filterable, then a tool's calls, then one call |
| Model | One row per API request, or the same time rolled up by cause, model and effort |
| Timeline | One row per turn: when it started, its span, model time, tool time and the prompt that started it |
| Context | Context, output and thinking per request, plus the session totals |
| Hooks | What only hooks record: approval time, retry tax, result sizes, cache rewrites, lifecycle, slash-command cost, streaming, loaded instructions |
| Subagents | Every subagent, with its own split, tools and calls |

Drilling in:

- **Overview → Model / Tools** opens that bucket's own tab. **You** and **Unaccounted**
  open in place, and `⏎` on a prompt shows its full text.
- **Tools → a tool → a call**: calls sorted by duration, then one call's input. `v` on
  **Bash** cycles by-recipe, by-command and the raw call list. An **Agent** or **Task**
  call opens its subagent.
- **Model → a request**: everything the transcript knows about one API call, including
  what it wrote.

  ```text
    #   Started   Total    1st blk  Out    tok/s   Ctx     Cause
  > 23  21:14:02  27s      3.3s     4.0k   146.0   74k     after Bash
    21  21:14:31  23s      4.9s     3.1k   138.1   69k     after Bash
    19  21:14:58  20s      19s      2.1k   101.2   61k     after Bash
  ```

  `v` switches to the same time grouped by cause, model and thinking effort.
- **Timeline → a turn**: every tool call and assistant message in it, in order.

### Keys

| Key | Action |
| --- | --- |
| `1`–`7` | Jump to that tab — always, drilled in or not |
| `←` `→` | Previous or next tab — always, drilled in or not |
| `↑` `↓` | Move the selection, or scroll Context and Hooks |
| `⏎` | Go deeper, or open the tab that owns the selected bucket |
| `Esc` | Go back one level |
| `v` | Switch a screen's own view (Bash lenses, Model requests vs. rollups) |
| `s` | Change sort order (tool table, request list) |
| `/` | Filter the tool table by name; while you type, every key goes to the filter until `⏎` or `Esc` |
| `x` | Hide or show stalled time (shown only when the session has any) |
| `i` | Show or hide the session's details: id, project path, branch, start time, how its timing was measured |
| `q` | Quit |

## Hooks (optional, Claude Code only)

The transcript records when a tool call started and ended, but not when you approved it
or how long the session sat closed. Hooks record those details for sessions started
after you install them.

```sh
ai-profiler install-hooks                   # 18 hook events
ai-profiler install-hooks --stream-timing   # + MessageDisplay, for time to first token
ai-profiler uninstall-hooks                 # restores your original settings.json
```

- `install-hooks` shows the `~/.claude/settings.json` diff and asks for confirmation before
  writing it. It backs up your settings first.
- From npm, the hook script is copied to `~/.claude/profiler/hooks/`, so it still works
  after `npx` clears its cache. The standalone build registers itself instead, as
  `ai-profiler hook`, from where it is installed; for Homebrew and Scoop that is the
  path that survives an upgrade (`opt`, `current`). Switching between the two and running `install-hooks`
  again replaces the other one's entries.
- Every hook event starts a short-lived process: about 25ms for the npm script and 60ms
  for the standalone build, which loads the whole CLI. All but `Stop`, `StopFailure` and
  `SessionEnd` run in the background, so Claude Code does not wait for them.
  `--stream-timing` fires many more events, because it runs on each chunk of streamed
  output.
- Events are written to `~/.claude/profiler/<sessionId>.jsonl`, and only as **sizes and
  identifiers**. Prompts, tool inputs, tool results and message text are stored as byte
  counts. The one exception is error and permission-denial messages, which are kept but
  cut to 200 characters.

With hooks installed, you get:

- **Tools** time split into dispatch overhead, your approval decision and execution.
- **Idle** as its own row. When you resume an old session, the days it sat closed are
  moved out of **You**.
- A **Hooks** tab showing failed calls, result sizes per tool and cache-rewrite cost.

## Menu bar app (macOS)

The menu bar app follows Claude Code and Codex session files and optionally [ChatGPT and Claude chats](#live-chat-monitoring-on-macos). Codex activity uses recorded turn start and completion events. A Codex chat counts as running while the `codex` process keeps its session file open. Missing completion events can leave a turn marked busy. CPU, memory and GPU come from each session's process tree: Claude Code's own process, or for Codex the `codex` process holding the chat's file (chats on one process share its figures, marked "shared"). Codex in a terminal runs that process as a background service shared by every terminal window, so the terminal window itself (about 30 MB) is not counted, and a chat stays running for about 90 seconds after you quit, until the service lets go of its file. Process controls and approval notifications use Claude Code's process registry and stay Claude Code only. ChatGPT exports and generic files are available through the CLI.

### Build locally

Use macOS 14+, Swift and a Node.js 25.5+ distribution with single executable support. Local builds are signed ad hoc.

```sh
macos/scripts/bundle.sh         # → macos/build/AI Profiler.app
open "macos/build/AI Profiler.app"
```

The menu bar shows how many sessions are working and today's token total. In Settings,
**Menu bar** chooses which values it shows: working sessions, today's tokens, today's cost,
and the CPU, memory and GPU of the AI sessions, Claude Code and Codex (each session's whole
process tree, so a browser a session starts for tests counts too). CPU is counted per core
like Activity Monitor, so 400% means four busy cores; **Settings → Menu bar → Count CPU** can
show it as a share of the whole Mac instead. Each session row also says how many cores it keeps
busy (`2.5 cores`), and the session window splits its CPU into performance and efficiency
cores on Apple silicon. macOS does not report which single core a process runs on, so no per-core figure. The popover
lists each session with its source, state, model, context size, tokens, CPU and memory,
plus a tokens-per-minute sparkline and — with hooks installed — the tool running right
now. Optional notifications fire when Claude finishes a long run or waits for approval.
The session window's **Processes** tab lists what makes up a session's CPU and memory, by
process name (`node ×14`, `esbuild ×6`).

When a session leaves something running after it or its command has ended — a dev server,
a headless browser, a test runner — the popover lists it under **Leftover processes**, with
the session that started it, how long it has run and what it uses, and an **End** button
(asks first; ends the process and everything it started). The app only knows processes it
saw inside a session, so it finds leftovers while it runs, not ones from before it started.

<p align="center"><img src="docs/screenshots/menu-bar.png" width="366" alt="The menu bar item when nothing runs, while a session works (a second spark), and while one waits for you (a raised hand)"></p>

Sessions are grouped: **Needs you** (with hooks installed) holds the ones waiting for
your approval, with an orange line naming the tool and how long it has waited; then
**Running**, and **Earlier today**, which folds away.

<p align="center"><img src="docs/screenshots/menu.png" width="400" alt="The popover below its menu bar item, with demo sessions"></p>

Each running session has a **Go to Chat** button and a `⋯` menu; right-clicking the row
opens the same menu.

- **Go to Chat** brings that chat forward wherever it lives. The app walks up from the
  session's process to the app that runs it: in VS Code (or Cursor, Windsurf) it opens the
  session's tab through the Claude Code extension, in Claude Desktop it opens the Code
  session, in Terminal or iTerm2 it selects the tab the session writes to (macOS asks once
  for permission to control it), and any other terminal is brought to the front. On an
  ended session the `⋯` menu offers **Resume Chat** instead.
- The `⋯` menu also opens the session in the profiler, reveals its transcript, and copies
  its id or `claude --resume <id>`.
- **Free *N* MB…**, last in the menu, quits the session's Claude Code process so macOS gets
  its memory back, after asking. The chat itself stays on disk; **Copy Resume Command**
  picks it up later. Before signalling, the app checks that the pid still belongs to that
  session, so a recycled pid is never touched.

Settings → **Memory** can do the same on its own: **Free idle sessions automatically**
frees a session once it has sat idle past a threshold you pick and holds at least the
memory you pick. It is off by default. Only idle sessions count, and a minute of real CPU
load in the session's process tree, like a background build, restarts the idle clock.
Sessions with an open detail window are kept. By default only terminal sessions are freed,
because an editor or the desktop app shows an error when its process goes away. A
notification says what was freed, and an ended session the app quit is marked "freed" or
"auto-freed" in the list and in its window.

Click a session and you get **everything the terminal UI has**, for that session, kept up
to date as it runs — the app asks the collector for the same profile artifact the CLI
builds, so no metric is computed twice. The tabs are [the same seven](#screens), in the
same order, showing the same figures; only the input differs, since a window can offer a
column header to sort by and a terminal cannot. The window's toolbar holds ⟳ to rebuild
the profile, ⓘ for the session's details (id, project path, branch, start time, turns
and requests), **Go to Chat** and the same `⋯` menu:

| Tab | In the app |
| --- | --- |
| Overview | The split bar, with clickable Model and Tools buckets and a toggle for stalled time; resumes; your prompts; the unaccounted causes; the heaviest tools; the token mix |
| Tools | The full table, sortable by any column and filterable, its columns hidden or shown from the header's right-click menu; beside it, in a pane you can widen, the selected tool's calls, its Bash lenses, and a call's own detail |
| Model | Five views of the Model bucket: the token split (by type), the time by cause, by model and by effort, and one row per request — click one for its full detail |
| Timeline | One row per turn, with its span and its model/tool split; click a turn for its whole prompt and its events |
| Context | Context and output per request as charts, with min/max/final and the session totals |
| Hooks | All eleven sections, the same ones the terminal UI prints |
| Subagents | Each subagent's own split, tools and calls |

<table>
  <tr>
    <td><img src="docs/screenshots/detail-overview.png" alt="Overview tab"><br><sub><b>Overview</b> — where the time went</sub></td>
    <td><img src="docs/screenshots/detail-tools.png" alt="Tools tab"><br><sub><b>Tools</b> — per-tool table</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/detail-model.png" alt="Model tab"><br><sub><b>Model</b> — token split and request views</sub></td>
    <td><img src="docs/screenshots/detail-timeline.png" alt="Timeline tab"><br><sub><b>Timeline</b> — one row per turn</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/detail-context.png" alt="Context tab"><br><sub><b>Context</b> — context and output per request</sub></td>
    <td><img src="docs/screenshots/detail-hooks.png" alt="Hooks tab"><br><sub><b>Hooks</b> — approvals, result sizes, parallelism, cache rewrites</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/detail-subagents.png" alt="Subagents tab"><br><sub><b>Subagents</b> — each subagent's own split</sub></td>
    <td><img src="docs/screenshots/detail-overview-dark.png" alt="Overview tab in dark mode"><br><sub>Dark mode</sub></td>
  </tr>
</table>

The screenshots come from a session recorded on a throwaway demo project, with a made-up
session list around it — none of them show a real session.

**If you can't find the icon**, your menu bar is full: macOS drops the items that do not
fit, silently, and a newly launched app goes to the back of the queue. The same window is
always reachable without it:

```sh
open -a "AI Profiler"   # opens the session list, icon or no icon
```

It also opens by itself on first launch. To win back space, quit another menu bar app, or
uncheck every value under **Menu bar** in the app's settings. An app with long menus, such as VS Code,
takes room from the same bar, so an item that is hidden there can reappear in Finder.

What it reads, every one to five seconds:

| Source | What it gives |
| --- | --- |
| `~/.codex/sessions/**/*.jsonl` | Codex messages, turn activity, model and token counts |
| `~/.claude/projects/**/*.jsonl` | tokens, context size, model, title, subagents |
| `~/.claude/sessions/<pid>.json` | which sessions are running, and busy vs. idle |
| `ps` over each session's process tree | CPU and memory, including MCP servers and tools |
| `~/.claude/profiler/<id>.jsonl` | the running tool and pending approvals (needs hooks) |

Notes and limits:

- Desktop chats require opt-in monitoring. Claude Code uses local logs automatically.
- The [live estimate](#reading-live-estimates) is replaced when a recorded cost arrives.
- `~/.claude/sessions/` is Claude Code's own internal format. Every field is treated as
  optional, and a file that does not parse is skipped.
- It bundles the collector as a Node single executable, so the machine running it needs
  no Node. Only building it does: Node >= 25.5 (for `node --build-sea`) and a Swift
  toolchain; the Command Line Tools are enough, Xcode is not required.

### Release a notarized build

A build that opens on any Mac with a double click is signed with a Developer ID and
notarized by Apple. `macos/scripts/release-local.sh` does all of it on your own Mac, the
same steps as the signed GitHub workflow: it builds and signs the app, notarizes and
staples it, packs and signs the disk image, notarizes and staples that, then checks both
the way a downloading Mac would.

Set up once:

1. Join the [Apple Developer Program](https://developer.apple.com/programs/) and create a
   **Developer ID Application** certificate (Xcode → Settings → Accounts → Manage
   Certificates). `security find-identity -v -p codesigning` shows its exact name.
2. Create an App Store Connect API key (Users and Access → Integrations) and store it in
   the keychain, so no script ever sees it:

   ```sh
   xcrun notarytool store-credentials ai-profiler --key AuthKey_XXXX.p8 --key-id XXXX --issuer XXXX
   ```

3. Put the official [nodejs.org](https://nodejs.org/) build of Node 25.5+ first on `PATH`;
   Homebrew's `node` cannot build the collector's single executable.

Then, from a clean commit:

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" pnpm macos:release
# → macos/build/AI-Profiler-App-macos-arm64.dmg (x64 on an Intel Mac)
```

`NOTARY_PROFILE` picks another keychain profile; `ALLOW_DIRTY=1` builds with uncommitted
changes. Everything it can check up front (identity, keychain profile, Node, a clean
tree) it checks before the build starts.

### The collector on its own

```sh
ai-profiler live          # NDJSON snapshot stream, one line per change
ai-profiler live --once   # one snapshot, then exit
```

Each line is a complete snapshot — a consumer never merges deltas. Send
`{"cmd":"rate","ms":1000}` on stdin to change the polling interval, `{"cmd":"refresh"}`
to force one now, or `{"cmd":"profile","id":"<session>"}` to get that session's full
profile artifact back on the same stream — the object `--json` writes, rebuilt only once
the transcript has grown. The collector exits when its stdin closes, so it never outlives the app
that spawned it. The shapes are in [`src/live/protocol.ts`](src/live/protocol.ts).

## How to read the numbers

- **Tool time includes approvals unless you have hooks.** One call where you stepped away
  can make a tool look slow, so check the **Median** column next to **Total**.
- **Stalled** time is part of Model time. A request is counted as stalled when it ran for
  over a minute and produced tokens at less than one tenth of the session's median rate,
  with a floor of 1 token/s. This usually means the machine slept or the stream hung.
  Failed API calls also count as stalled. Press `x` to exclude stalled time from the
  percentages.
- **Cost in saved profiles** is shown only when the transcript contains Claude Code's own `cost-state`
  record. It is never estimated from token counts. It uses API rates, so on a subscription
  it is not what you pay.
- **The first block of each request** also includes queueing and reading the prompt,
  because the transcript can't separate them. See
  [`docs/otel-model-timing-findings.md`](docs/otel-model-timing-findings.md).

## JSON output

Each run writes a profile to `~/.ai-profiler/profiles/<sessionId>.json`, or to the
path given with `--out`, before it opens the UI. With `--json`, or when stdin is not a
terminal, it writes the file, prints its path and exits.

```sh
aiprof 7801be40 --json --out profile.json && jq '.timeline' profile.json
```

- `timeline.modelMs` includes stalled time. Subtract `modelBreakdown.suspectMs` to exclude it.
- `hooks` and `phases` are `null` when the session has no hook data.
- `schemaVersion` is `"0.2"`. The format may change in any `0.x` release, so pin the
  version if you build tools on it.

## Privacy

`ai-profiler` reads local files only and makes no network calls. Its output stays on
your machine. Profiles may contain prompts, replies, file paths and tool arguments. Review them before sharing.

## Development

```sh
pnpm install
pnpm verify         # build + unit tests
pnpm build:binary   # the standalone executable for this machine (needs Node >= 25.5)
pnpm macos:test     # Swift tests for the menu bar app
pnpm macos:build    # assemble AI Profiler.app
```

While working on the app, point it at a collector built from the checkout instead of the
bundled one, and render a view to a PNG without clicking through the menu bar:

```sh
export AIPROF_LIVE="node $PWD/dist/live/main.js"
swift run --package-path macos AIProfilerBar
macos/.build/debug/AIProfilerBar --render-png shot.png [--tab tools] [--dark]
```

`--render-png` draws the popover (below a strip of menu bar with `--menu-bar`), the menu bar
item's states with `--menu-bar-states`, or a detail tab with `--tab`, from real collector data,
or with `--fixture <dir>` from a saved snapshot and profile instead.
`macos/scripts/screenshots.sh` renders every README screenshot that way from
[`macos/fixtures/demo`](macos/fixtures/demo), so none of them show a real session.
`AIPROF_PROFILE_JSON=<a --json artifact> pnpm macos:test` additionally checks that the
Swift models still decode a profile from one of your own sessions.

`test/corpus.test.ts` runs against your real transcripts in `~/.claude/projects/` and is
skipped when that directory doesn't exist, as in CI. Set `AIPROF_REFERENCE_CORPUS=1` to require both historical reference versions (2.1.219 and 2.1.273).

## License

MIT (see package.json).
