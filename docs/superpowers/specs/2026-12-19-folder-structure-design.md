# Ordnerstruktur aufräumen — Design

Datum: 2026-12-19 · Größe: kleine Änderung (nur Verschiebungen + Import-Pfade)

## Warum

Bevor die UI/UX überarbeitet wird, sollen Dateien schneller zu finden sein — für
Menschen und Agents. Heute liegen in `src/tui/` rund 45 Dateien flach
nebeneinander, in der Mac-App 14 Dateien flach neben `Detail/`.

## Ziele

- Innerhalb der bestehenden Ordner nach Rolle gruppieren (Tab, Screen, Widget …).
- Kein Verhalten ändert sich. `pnpm verify` und `pnpm macos:test` bleiben grün.
- Git-Historie bleibt erhalten (`git mv`).

## Nicht-Ziele

- Keine Aufteilung in eigene Pakete (kein Monorepo `packages/` / `apps/`).
- Kein Umbenennen von Dateien, Typen oder Funktionen.
- `src/artifact`, `src/cli`, `src/hooks`, `src/live`, `src/metrics`, `src/model`,
  `src/parse` und `macos/Sources/ProfilerBarCore` bleiben, wie sie sind.

## Anti-Ziele

- Build-, Release- oder CI-Pfade ändern sich nicht — der pausierte Release soll
  danach ohne Anpassung weiterlaufen.
- `README.md` wird nicht angefasst (enthält die offene Änderung des Release-Agents).

## Ansätze

1. **Ordnung innerhalb der Ordner** (gewählt): nur Unterordner + Import-Pfade.
   Klein, risikoarm, Workflows bleiben gültig.
2. **Monorepo mit getrennten Paketen**: CLI und Mac-App als eigene Pakete.
   Saubere Trennung, aber ändert Build-Pfade und alle Workflows — abgelehnt,
   weil es nicht das Problem ist und den Release blockiert.

## Neue Struktur

### `src/tui/`

| Ordner | Dateien (jeweils mit ihrem `.test.tsx`) |
| --- | --- |
| `src/tui/` (bleibt) | `App.tsx`, `SessionPicker.tsx`, `shell.ts`, `format.ts` |
| `tabs/` | `Overview`, `Tools`, `Model`, `Timeline`, `Context`, `Hooks`, `Subagents` |
| `screens/` | `CallDetail`, `CallList`, `BashGroupCalls`, `ToolDetail`, `SubagentDetail`, `PromptDetail`, `PromptPointDetail`, `ModelRequests` |
| `widgets/` | `Sparkline`, `Spinner`, `TimeSplitBar`, `ToolTable`, `CategoryBreakdown` |

Regel: **Tab** = registriert sich als oberster Tab. **Screen** = wird auf den
Nav-Stack gelegt. **Widget** = reiner Baustein ohne eigene Navigation.

Betroffene Importe außerhalb: `src/cli/index.ts` (Tab-Registrierung per
Side-Effect-Import, Reihenfolge = Tab-Reihenfolge) und `src/cli/resolve-session.ts`.

### `macos/Sources/AIProfilerBar/`

| Ordner | Dateien |
| --- | --- |
| `App/` | `App.swift`, `AppSettings.swift`, `Actions.swift`, `PreviewRenderer.swift` |
| `Services/` | `LiveStore.swift`, `Notifier.swift`, `ChatGPTMonitor.swift` |
| `Popover/` | `PopoverView.swift`, `SessionRow.swift`, `ChatGPTActivityRow.swift`, `UsageView.swift` |
| `Detail/` | `SessionDetailView.swift` + bestehende Tabs |
| `Settings/` | `SettingsView.swift` |
| `Shared/` | `Components.swift` |

Swift Package Manager findet Unterordner automatisch; `Package.swift` und die
Skripte unter `macos/scripts/` referenzieren keine Quelldateipfade.

### Agent-Anweisungen

`AGENTS.md` und `CLAUDE.md` sind identisch. `AGENTS.md` behält den Inhalt,
`CLAUDE.md` importiert ihn per `@AGENTS.md`, damit beide nicht auseinanderlaufen.

## Prüfung

- `pnpm verify` (Build + alle Vitest-Tests, die auch die verschobenen Tests finden).
- `pnpm macos:test` und ein `swift build` der App.
- Ein Commit pro Bereich (TUI, Mac-App, Agent-Anweisungen), Conventional Commits.
