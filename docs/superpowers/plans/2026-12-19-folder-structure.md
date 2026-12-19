# Ordnerstruktur aufräumen — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Dateien in `src/tui/` und `macos/Sources/AIProfilerBar/` nach Rolle in Unterordner gruppieren, ohne Verhalten zu ändern.

**Architecture:** Reine Verschiebungen per `git mv`, danach relative Import-Pfade in TypeScript anpassen. Swift braucht keine Pfadanpassung (SwiftPM sammelt Unterordner automatisch).

**Tech Stack:** TypeScript (NodeNext, `.js`-Importendungen), Vitest, SwiftPM.

**Spec:** `docs/superpowers/specs/2026-12-19-folder-structure-design.md`

## Global Constraints

- Nur `git mv`, kein Umbenennen von Dateien, Typen oder Funktionen.
- `README.md` nicht anfassen und nicht mitcommitten (offene Release-Änderung).
- Keine Änderung an `.github/`, `scripts/`, `macos/scripts/`, `package.json`, `Package.swift`.
- Commits nur per Pfad, Conventional Commits auf Englisch, vorher `pnpm verify`.

## Review Focus

1. Tab-Reihenfolge: Side-Effect-Importe in `src/cli/index.ts` behalten ihre Reihenfolge (Overview, Tools, Model, Timeline, Context, Hooks, Subagents).
2. Tests mit `vi.mock("./x.js")` oder dynamischem `import()` — Pfade müssen mitwandern, sonst mockt der Test still ins Leere.
3. Importe aus `src/tui/*` nach `../artifact`, `../metrics` usw. bekommen in Unterordnern ein zusätzliches `../`.
4. `tsc` schließt Tests aus — Testimporte prüft nur `vitest run`, also muss die volle Suite laufen.
5. Gebündelter Binary-Build (`scripts/build-binary.sh`) nutzt `dist/cli/bin.js` als Einstieg und bleibt damit gültig.

---

### Task 1: TUI umziehen

**Files:** siehe Tabelle im Spec (`tabs/`, `screens/`, `widgets/`, jeweils mit Tests); Modify: `src/cli/index.ts`, `src/cli/resolve-session.ts`, alle verschobenen Dateien.

- [ ] `git mv` aller Dateien laut Spec.
- [ ] Relative Importe neu berechnen (Skript: jede Datei unter `src/`, jeden `from "./…"`/`"../…"`-Pfad gegen die alte Lage auflösen und relativ zur neuen Lage neu schreiben; auch `vi.mock` und `import()`).
- [ ] `pnpm verify` → Build ohne Fehler, alle Tests grün (gleiche Testanzahl wie vorher).
- [ ] Commit: `refactor(tui): group components into tabs, screens and widgets`.

### Task 2: Mac-App umziehen

**Files:** siehe Tabelle im Spec (`App/`, `Services/`, `Popover/`, `Detail/`, `Settings/`, `Shared/`).

- [ ] `git mv` laut Spec.
- [ ] `swift build --package-path macos` → Build complete; `pnpm macos:test` → alle Tests grün.
- [ ] Commit: `refactor(macos): group app sources by feature`.

### Task 3: Agent-Anweisungen zusammenführen

**Files:** Modify: `CLAUDE.md` (Inhalt → `@AGENTS.md`).

- [ ] `CLAUDE.md` durch `@AGENTS.md` ersetzen; `AGENTS.md` unverändert.
- [ ] Commit inkl. Spec und Plan: `docs: point CLAUDE.md at AGENTS.md and add structure spec`.
