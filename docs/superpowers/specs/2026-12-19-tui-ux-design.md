# Terminal-UI UX-Überarbeitung — Design

Datum: 2026-12-19 · Größe: Projekt (Rahmen der TUI + kleine Korrekturen in Tabs)

## Warum

Die Terminal-UI soll sich wie die überarbeitete Mac-App anfühlen: das Wichtige
sofort, Seltenes einen Tastendruck entfernt. Heute stehen über jedem Tab rund
zehn Zeilen fester Kopf, Listen zeigen fest 15 Zeilen, und in einem
80 × 24-Terminal läuft fast jeder Tab unten aus dem Bild.

## Ziele

1. Kopf + Tab-Leiste belegen höchstens 6 Zeilen.
2. Bei 80 × 24 passt jeder Tab ohne Überlauf ins Terminal; größere Terminals
   zeigen mehr Listenzeilen.
3. Session-ID, voller Pfad, Startzeit, Turns, Requests und der volle
   Timing-Hinweis sind per `i` erreichbar.
4. Tabs per Zifferntaste direkt erreichbar; der aktive Tab ist auch ohne Farbe
   erkennbar.
5. Einheitliche Tastenhinweise auf jedem Tab und jeder Unteransicht.

## Nicht-Ziele

- Keine Änderung an Messwerten, Berechnungen, Profil-Artefakt oder CLI-Optionen.
- Der Overview-Tab behält seinen Aufbau (Zeitaufteilung oben, darunter die
  Details der gewählten Kategorie). *Korrektur gegenüber dem ersten Vorschlag:*
  "Output / Context read back" im Overview ist keine Doppelung, sondern das
  Detail der Kategorie "Model", die vorausgewählt ist; es bleibt.
- Overview wird nur kompakter (Leerraum, Notiz einzeilig, siehe "Höhe").
- Kein Umbau der Unteransichten (ToolDetail, CallDetail, SubagentDetail …)
  außer Listenhöhe und Hinweiszeile.
- `SessionPicker` (Auswahl vor dem Profil) bleibt unverändert, bis auf die
  Listenhöhe.

## Anti-Ziele

- Ein Tastendruck während der Filtereingabe (`/` im Tools-Tab) löst eine globale
  Aktion aus (Tab-Wechsel, Beenden, Info).
- Eine Angabe aus dem heutigen Kopf oder Hinweis ist danach nirgends mehr zu sehen.
- Bei 80 × 24 wird ein Tab abgeschnitten, ohne dass man den Rest per Taste
  erreicht.

## Ansätze

1. **Rahmen umbauen, Tabs nur punktuell** (gewählt): Kopf, Hinweis, Tab-Leiste,
   Tastensteuerung und Listenhöhe zentral in `App.tsx`/`shell.ts`; in den Tabs
   nur Listenhöhe, Hinweiszeile und die vier Darstellungsfehler.
2. **Vollbild-TUI mit festem Layout** (Kopf oben, Inhalt scrollt in fester
   Box, Fuß unten, alternate screen): wirkt wie ein echtes Vollbildprogramm,
   aber jeder Tab müsste auf ein Box-Layout mit gemessener Höhe umgebaut
   werden — abgelehnt, zu groß für den Nutzen.
3. **Nur die Darstellungsfehler beheben**: schnell, löst aber weder Kopfhöhe
   noch Überlauf — abgelehnt.

## Skizze (80 × 24)

```
Codebase architecture and bug survey
acme-shop · 2m 6s · 697k tokens · $0.50 · Sonnet 5.5
────────────────────────────────────────────────────────────────────────────────
1 Overview  2 Tools  3 Model  4 Timeline  5 Context  6 Hooks  7 Subagents
⚠ Hooks no longer installed · run ai-profiler install-hooks for future sessions

> Model        ██████████████████████░░░░░░░░ 73% (1m 32s)
  Tools        ░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░ 1.4% (1.7s)
  …
↑↓ category · ⏎ Model tab · ←→/1-7 tabs · i info · q quit
```

Info-Ansicht (`i`):

```
Codebase architecture and bug survey
acme-shop · 2m 6s · 697k tokens · $0.50 · Sonnet 5.5
────────────────────────────────────────────────────────────────────────────────
Session   claude · 7c1f3a52-9e4b-4d2a-b8f1-2d6e0a9c4f17
Project   /Users/alex/code/acme-shop
Branch    master
Started   2026-10-18 18:03
Ran       span 2m 6s · 5 turns · 16 requests
Usage     697k tokens · $0.50 · Sonnet 5.5
Timing    This session was measured with hooks, but they are no longer
          installed. Run `ai-profiler install-hooks` to split execution,
          approval, and idle time precisely on future sessions.

i or Esc close · q quit
```

## Regeln

### Kopf (2 Zeilen, jeder Tab)

- Zeile 1: Titel fett (`session.title ?? session.sessionId`), einzeilig,
  hinten gekürzt.
- Zeile 2, gedimmt, einzeilig, hinten gekürzt:
  `<Projektname> · <Span> · <Tokens> tokens · <Kosten> · <Modelle>`.
  Projektname = letzte Pfadkomponente von `projectPath`, fehlt er:
  `(unknown project)`. Kosten: `formatUsd(cost.totalCostUSD)`, sonst
  `cost —`. Die langen Kosten-Erklärungen von heute stehen in der Info-Ansicht.
- Danach Trennlinie, dann die Tab-Leiste.

### Tab-Leiste

- `1 Overview  2 Tools  3 Model  4 Timeline  5 Context  6 Hooks  7 Subagents`
  (Nummer = Position in `getTabs()`; der `[n/7]`-Zähler entfällt).
- Aktiv: fett, unterstrichen, cyan. Inaktiv: gedimmt.

### Timing-Hinweis (eine Zeile, nur im Overview-Tab)

Steht unter der Tab-Leiste nur, wenn der Overview-Tab aktiv ist. Gleiche
Bedingungen wie heute (`ToolTimingCaveat`), neue Kurztexte (alle ≤ 80 Zeichen):

| Fall | Farbe | Text |
| --- | --- | --- |
| Provider nicht Claude | cyan | `ℹ Timing comes from message timestamps; missing token counts show as 0` |
| Hooks fehlen, Session abgeleitet | gelb | `⚠ Hooks not installed: tool time is derived · run ai-profiler install-hooks` |
| Hooks fehlen, Session gemessen | gelb | `⚠ Hooks no longer installed · run ai-profiler install-hooks for future sessions` |
| Hooks da, Session abgeleitet | cyan | `ℹ Tool time is derived: this session predates your hook install` |
| Hooks da, gemessen | — | (keine Zeile) |

Der heutige Langtext steht unverändert in der Info-Ansicht unter `Timing`.

### Info-Ansicht (`i`)

- `i` öffnet sie von jedem Tab und jeder Tiefe aus; sie ersetzt den Tab-Inhalt
  (Kopf bleibt). `i` oder `Esc` schließt sie und kehrt genau dorthin zurück,
  wo man war (gleicher Tab, gleiche Unteransicht, gleiche Auswahl).
- Zeilen: `Session` (Provider · ID), `Project` (voller Pfad), `Branch`,
  `Started`, `Ran` (Span · Turns · Requests), `Usage` (Tokens · heutiger
  Kostentext inkl. "(recorded when the session exits)" bzw. "cost
  unavailable" · Modelle), `Timing` (heutiger Langtext, falls es einen gibt,
  plus die volle Idle-Notiz des Overview, falls es eine gibt).
  Fehlende Werte `—`. Label-Spalte wie heute `HeaderRow`, Werte umbrechen.
- Solange sie offen ist, wirken `←→`/`1-7` nicht (erst schließen).

### Tasten

- Global, auf jeder Tiefe: `←→` Tab wechseln (wie heute), `1`–`7` Tab direkt,
  `i` Info, `q` beenden.
- Model-Tab: die Ansichtstasten `1`–`5` entfallen; `v` wechselt die Ansicht wie
  bisher. (Entscheidung des Designers, weil die Ziffern jetzt global sind.)
- **Texteingabe hat Vorrang:** Solange eine Eingabe offen ist (heute nur der
  Tools-Filter nach `/`), ignoriert der globale Handler alle Tasten. Das behebt
  nebenbei, dass `q` im Filter heute das Programm beendet. Umsetzung über einen
  gemeinsamen Mechanismus in `shell.ts`, den jede künftige Eingabe nutzt.

### Hinweiszeile

- Jeder Tab und jede Unteransicht endet mit einer gedimmten Zeile:
  `<lokale Tasten> · ←→/1-7 tabs · i info · q quit`. Der globale Teil kommt aus
  einem gemeinsamen Helfer, damit er überall gleich ist.
- Hooks- und Context-Tab bekommen eine (heute fehlt sie bzw. ist unvollständig).

### Höhe

- Die verfügbare Höhe kommt aus der Terminalhöhe (`stdout.rows`, unbekannt → 24)
  und wird bei Größenänderung neu berechnet.
- Jede Liste, die heute `VISIBLE_ROWS = 15` nutzt (`ToolTable`, `Timeline`,
  `Subagents`, `CallList`, `ModelRequests`, `CategoryBreakdown`,
  `SessionPicker`), zeigt so viele Zeilen, wie nach Rahmen (6 Zeilen), eigenen
  Zeilen der Ansicht und Hinweiszeile übrig bleiben — mindestens 5.
- **Gemeinsame Scroll-Ansicht** (vom Nutzer gewählt): ein Widget, das eine
  Liste von Zeilen rendert, mit `↑↓` scrollt (eine Zeile je Druck) und über/unter
  dem sichtbaren Teil gedimmt `↑ n more` / `↓ n more` zeigt. Genutzt von:
  - **Hooks-Tab** (heute ohne Tasten),
  - **Context-Tab** (heute ohne Tasten).
  Inhalt und Reihenfolge bleiben gleich. Die Scroll-Ansicht schneidet den
  Inhalt in einer Box fester Höhe ab und misst seine gerenderte Höhe; Zeilen
  dürfen daher wie heute umbrechen und werden korrekt mitgezählt (geprüft per
  Spike mit Ink 7.1.1: `overflowY="hidden"` + negativer `marginTop` +
  `measureElement`).
- **Overview wird kompakter statt zu scrollen** (vom Nutzer gewählt), damit
  `↑↓` weiter die Kategorie wählt:
  - keine Leerzeile zwischen Zeitaufteilung, Notiz und Detailbereich, und
    keine Leerzeilen innerhalb des Model-Details (`ModelBreakdownTable`
    zwischen "measured …", "Output" und "Context read back"). Das Widget ist
    dasselbe wie in der Model-Ansicht "By type", die damit ebenfalls
    kompakter wird (Entscheidung des Designers);
  - die Idle-Notiz ("Idle: 3.0s moved out of You — …") wird auf eine Zeile
    gekürzt und hinten abgeschnitten; der volle Text steht in der Info-Ansicht
    unter `Timing` als zweiter Absatz, wenn es ihn gibt.
  - Inhalte und Zahlen bleiben vollständig; nur Leerraum und Umbruch ändern sich.
- Maßstab: Bei 80 × 24 und der Demo-Session passt jeder Tab in höchstens 23
  Zeilen; was nicht passt, ist per `↑↓` erreichbar (Hooks, Context, Listen).

### Korrekturen

- Overview: Label-Spalte der Zeitaufteilung so breit, dass zwischen dem
  längsten Label (`Unaccounted`) und dem Balken ein Leerzeichen bleibt.
- Hooks: Leerzeichen zwischen Datei und Ladegrund (`CLAUDE.md` / `session_start ×5`).
- Hooks: Singular `1 call` statt `1 calls` (beide Stellen).
- Timeline: Ein Auslöser, der mit einem XML-Tag beginnt (`<task-notification>…`),
  wird als gedimmtes `[task-notification]` gezeigt statt als roher Text.
- Doc-Kommentar im `Header` (Verweis auf `SessionDetailView.swift`) an die neue
  Aufteilung anpassen; beide Oberflächen zeigen jetzt einen kurzen Kopf und
  Details auf Abruf.

## Prüfung

- Vitest mit `ink-testing-library` (wie bestehende Tests): Kopf hat 2 Zeilen
  vor der Trennlinie; `i` öffnet/schließt und stellt Unteransicht wieder her;
  `3` springt zum Model-Tab; `q` und `3` im Tools-Filter landen im Filter;
  Hinweis-Kurztext je Fall; Listenhöhe folgt einer kleineren `rows`-Angabe;
  Hooks scrollt; die vier Korrekturen.
- `pnpm verify` grün. Zusätzlich alle Tabs mit der Demo-Session bei 80 × 24
  rendern und ansehen. Das Render-Skript ist eine lokale Prüfung im
  Scratchpad (rendert `App` direkt aus `macos/fixtures/demo/profile.json`) und
  wird nicht committet (Entscheidung des Designers: die CLI kann kein
  `profile.json` laden, und neue CLI-Optionen sind Nicht-Ziel).
- Ink zeichnet bei Ausgabe ≥ `stdout.rows` den ganzen Schirm neu; "passt" heißt
  daher höchstens `rows − 1` Zeilen (bei 24 also 23).
- Die README (Abschnitt "What it looks like" mit altem Kopf und `[1/7]`) wird
  in diesem Projekt nicht angefasst, weil dort die uncommittete Änderung des
  Release-Agents liegt; sie wird nach dessen Commit nachgezogen.
- `ToolDetail` (`VISIBLE_GROUP_ROWS = 15`) folgt derselben Höhenregel wie die
  übrigen Listen.
- Alle Prüfungen lokal, kein GitHub.

## Dem Builder überlassen

- Genaue Zahl der Rahmenzeilen pro Ansicht, solange das 80 × 24-Kriterium hält.
- Wie der Texteingabe-Vorrang technisch umgesetzt wird (Context, Ref, Store).
- Wo der Hinweiszeilen-Helfer und der Höhen-Hook liegen.
