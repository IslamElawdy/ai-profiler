# Mac-App UX-Überarbeitung — Design

Datum: 2026-12-19 · Größe: Projekt (drei Oberflächen der Mac-App)

## Warum

Vor dem Release soll sich die Menüleisten-App wie eine echte Mac-App anfühlen,
nicht wie ein Entwickler-Werkzeug. Heute ist die destruktivste Aktion
("Free … MB") das lauteste Element im Popover, wartende Sessions gehen unter,
und das Detailfenster verbraucht ein Viertel seiner Höhe für Kopfzeilen.

## Ziele

1. Eine Session, die auf Freigabe wartet, ist im Popover sofort sichtbar und mit
   einem Klick erreichbar.
2. "Speicher freigeben" ist nie die Hauptaktion und passiert nie ohne Rückfrage.
3. Das Detailfenster zeigt den Inhalt der Tabs früher; seltene Angaben liegen
   einen Klick entfernt statt dauerhaft im Kopf.
4. Der Tools-Tab nutzt die Fensterbreite: Tabelle und Aufrufe nebeneinander,
   keine leeren Streifenzeilen.

## Nicht-Ziele

- Keine Änderung an Messwerten, Berechnungen, Collector oder Protokoll.
- Usage-Fenster, Einstellungen, ChatGPT-/Claude-Chat-Zeilen
  (`ChatGPTActivityRow`), Popover-Kopf und -Fuß bleiben unverändert.
- Die übrigen Detail-Tabs (Overview, Model, Timeline, Context, Hooks,
  Subagents) bleiben unverändert.
- Terminal-UI: kommt in einem eigenen Schritt danach.

## Anti-Ziele (wäre ein Fehlschlag, auch wenn es technisch läuft)

- Ein Prozess wird ohne Bestätigung beendet.
- Eine Angabe, die heute im Detail-Kopf steht, ist danach nirgends mehr erreichbar.
- `macos/scripts/screenshots.sh` bricht oder liefert leere Bilder.
- Die automatische Freigabe (Settings → Memory) fragt plötzlich nach —
  die Rückfrage gilt nur für den manuellen Weg.

## Ansätze

1. **Gezielte Überarbeitung der drei Stellen** (gewählt): Popover-Zeile,
   Detail-Kopf mit Fenster-Toolbar, Tools-Tab als Seite-an-Seite.
   Bestehende Komponenten bleiben, nur Anordnung, Gewichtung und Wege ändern sich.
2. **Komplettes Redesign mit neuer Navigation** (Sidebar-Fenster mit Sessionliste
   links, Detail rechts): moderner, aber verschiebt den Release deutlich und
   ändert, wie die App grundsätzlich benutzt wird — abgelehnt.
3. **Nur Feinschliff** (Farben, Abstände, Button-Stil): schnell, löst aber weder
   die untergehende Wartezeile noch den überladenen Kopf — abgelehnt.

## 1. Menüleisten-Popover

### Skizze

```
┌──────────────────────────────────────────────────────┐
│ Today                                1      1     1   │
│ 5.0M tokens · $3.96 session costs  waiting working idle│
├──────────────────────────────────────────────────────┤
│ NEEDS YOU                                             │
│ ● Migrate auth to the OAuth device flow         1.6M  │
│   [CLI] acme-auth · Sonnet 5.5 · ctx 104k             │
│   ✋ Needs approval · Bash · 12s                       │
│   ∿∿∿  CPU 0% · 287 MB          [ Go to Chat ]  (⋯)   │  ← Go to Chat in Akzentfarbe
│ RUNNING                                               │
│ ● Codebase architecture and bug survey          697k  │
│   [VS Code] acme-shop · Sonnet 5.5 · ctx 49k          │
│   ∿∿∿  ⚙ Bash · 5s   CPU 14% · 412 MB [Go to Chat] (⋯)│  ← Go to Chat neutral
│ ● Draft the v0.4 release notes                  566k  │
│   [Desktop] acme-docs · Opus 5.5 · ctx 38k   21m ago  │
│   ───   CPU 0% · 198 MB             [Go to Chat] (⋯)  │
│ › EARLIER TODAY · 2                                   │
├──────────────────────────────────────────────────────┤
│ ▥ Usage                                       ⚙  ⏻   │
└──────────────────────────────────────────────────────┘
```

### Regeln

- **Abschnitte:** Lebende Sessions werden in zwei Abschnitte geteilt:
  `NEEDS YOU` (Zustand `.waiting`) und darunter `RUNNING` (`.busy`, `.idle`).
  `NEEDS YOU` erscheint nur, wenn mindestens eine Session wartet. Innerhalb eines
  Abschnitts bleibt die Reihenfolge des Snapshots erhalten (stabile Aufteilung).
  Die Aufteilung ist eine reine Funktion in `ProfilerBarCore`, damit sie
  getestet werden kann. `EARLIER TODAY` bleibt wie heute.
- **Wartezeile:** Eine wartende Session bekommt eine eigene Zeile unter den
  Details, in Orange, nie abgeschnitten: `✋ Needs approval · <Tool> · <Dauer>`.
  Die Dauer läuft live wie heute in `ActivityText`. In der Aktionszeile
  darunter entfällt dann die Aktivitätsanzeige (sie steht ja schon darüber).
  - Der Collector setzt `.waiting` nur bei `activity.kind == .permission`
    (`src/live/collector.ts`), also nur mit installierten Hooks. Ohne Hooks
    erscheint `NEEDS YOU` nie; der bestehende Hooks-Hinweis im Popover bleibt
    dafür der Weg. Fehlt bei `.waiting` trotzdem die Aktivität, zeigt die
    Zeile `✋ Needs approval` ohne Tool und Dauer (nur defensiv).
  - Bekannte Grenze (bewusst so belassen, Entscheidung des Designers): Hooks
    melden keine erteilte Freigabe, ein freigegebener, noch laufender Aufruf
    bleibt bis zu seinem `PostToolUse` "Needs approval". Das ist heute schon
    so; eine Korrektur gehört in den Collector und ist hier Nicht-Ziel.
- **Aktionszeile (lebende Sessions):** Sparkline · Aktivität (nur bei nicht
  wartenden) · `CPU x% · y MB` · `Go to Chat` · `⋯`.
  - `Go to Chat` ist in der Akzentfarbe, wenn die Session wartet, sonst im
    neutralen Stil (beides der bestehende `DefaultPushButtonStyle`).
  - Bei Codex-Sessions gibt es wie heute kein `Go to Chat`; dann steht nur `⋯`.
  - Speicher steht immer als Text neben der CPU, nicht mehr auf einem Button.
  - Die Aktivität (`⚙ Bash · 5s`) bekommt Vorrang beim Platz: Sparkline und
    CPU-/Speichertext dürfen schrumpfen bzw. kürzen, der Tool-Name nicht.
- **`⋯`-Menü** (kleiner randloser Button, Symbol `ellipsis.circle`, Tooltip
  "More"): enthält dieselben Einträge wie das heutige Kontextmenü der Zeile,
  danach eine Trennlinie und `Free 412 MB…` (bzw. `Free Memory…` ohne
  Speicherwert), nur wenn heute der Free-Button erscheinen würde
  (`state.isLive && pid != nil`). Das Kontextmenü (Rechtsklick) bekommt
  denselben Eintrag, damit beide Wege gleich sind.
- **Rückfrage vor dem Freigeben** (gilt für Popover und Detailfenster, eine
  gemeinsame Funktion in `Actions`), als `NSAlert`, weil das Popover oft nicht
  das Key-Window ist:
  - Titel: `Free 412 MB?` (ohne Speicherwert: `Free this session's memory?`)
  - Text: `This quits the Claude Code process for "<Session-Titel>". The chat is kept — continue it later with claude --resume.`
  - Buttons: `Free Memory` (Standard), `Cancel`.
  - Die automatische Freigabe läuft weiter ohne Rückfrage.
- Klick auf die Zeile öffnet wie heute das Detailfenster. Beendete Zeilen und
  ChatGPT-/Claude-Chat-Zeilen bleiben unverändert.

## 2. Detailfenster

### Skizze

```
┌ Fenster-Toolbar ─────────────────────────────────────────────────────────┐
│                                        ⟳   ⓘ   [↗ Go to Chat]   (⋯)       │
└──────────────────────────────────────────────────────────────────────────┘
  ● Working  [VS Code]  ⚙ Bash · 5s                      CPU 14% · 412 MB
  Codebase architecture and bug survey
  acme-shop · ⑂ master
  Span 2m 6s     Tokens 697k     Cost $0.50     Model Sonnet 5.5
  (Hinweis zu Tool-Timings, wie heute)
  [ Overview | Tools | Model | Timeline | Context | Hooks | Subagents ]
─────────────────────────────────────────────────────────────────────────
  Tab-Inhalt …
```

### Regeln

- **Toolbar** (`.toolbar` am Fenster, rechts ausgerichtet), von links nach rechts:
  1. `⟳` Rebuild the profile now (wie heute).
  2. `ⓘ` Info — öffnet ein Popover (siehe unten).
  3. `Go to Chat` / `Resume Chat` mit Symbol `arrow.up.forward.app`, als
     Button mit Rahmen; nur wenn heute vorhanden (`live != nil`).
  4. `⋯` Menü: `Open in Profiler`, `Reveal Transcript` (deaktiviert ohne
     Transcript), `Copy Session ID`, `Copy Resume Command`, Trennlinie,
     `Free 412 MB…` (nur wenn `isLive && pid != nil`, mit derselben Rückfrage).
- **Statuszeile:** Punkt, Zustand, Quelle, Aktivität wie heute; rechts
  `CPU x% · y MB`, nur bei lebenden Sessions.
- **Titel** bleibt im Inhalt (nicht in der Toolbar), damit die Screenshots ihn
  weiter zeigen — `PreviewRenderer` zeichnet nur den Inhalt, nicht die Toolbar.
- **Unterzeile:** Projektname (letzte Pfadkomponente) und Branch, normale
  Schrift statt Monospace. Kein UUID, kein voller Pfad mehr im Kopf.
- **Kennzahlen:** nur noch `Span`, `Tokens`, `Cost`, `Model` (gleiche Werte und
  Tooltips wie heute), plus `Ended`, wenn die Session freigegeben wurde. Ohne
  Profil (lädt noch) wie heute `Tokens` und `Context`.
- **Info-Popover (`ⓘ`)**: zweispaltige Liste mit allem, was aus dem Kopf
  wandert — `Session ID` (markierbar, mit Kopier-Button), `Project` (voller
  Pfad, markierbar), `Branch`, `Started`, `Turns`, `Requests`. Fehlende Werte
  als `—`.
- Tool-Timing-Hinweis und Tab-Auswahl bleiben, wie sie sind.
- Der Kommentar "gleiche Felder wie der Terminal-Kopf" (`src/tui/App.tsx`)
  stimmt danach nicht mehr; er wird angepasst. Die Terminal-UI zieht im
  nächsten Schritt nach.

## 3. Tools-Tab

- `VSplitView` wird `HSplitView`: Tabelle links (min. 560 pt), Aufrufe rechts
  (min. 300 pt). Die Spalte `Tool` bekommt eine Mindestbreite von 120 pt; ist
  die Tabelle schmaler als ihre Spalten (≈ 660 pt), scrollt sie horizontal,
  statt die `Tool`-Spalte zusammenzudrücken.
- Leere Streifenzeilen entfallen (`.alternatingRowBackgrounds(.disabled)`).
- Alle Spalten bleiben standardmäßig sichtbar. Über das Kontextmenü des
  Tabellenkopfs lassen sich Spalten aus- und einblenden; die Auswahl wird
  gespeichert (`TableColumnCustomization` + `@AppStorage`).
- Der Platzhalter "Select a tool to see its calls" steht rechts, vertikal
  zentriert.
- **Fenstergröße** des Session-Fensters: `defaultSize` 1180 × 760 (heute
  560 × 560, kleiner als das Minimum), `minWidth` 880 (heute 720),
  `minHeight` bleibt 520.
- **Screenshots:** `PreviewRenderer` rendert das Detailfenster künftig in
  1180 × 760 statt 900 × 680 (`App/PreviewRenderer.swift`), also in der
  Standardgröße, die Nutzer sehen. Alle `detail-*.png` ändern damit ihre Größe.

## Prüfung

- Unit-Test in `ProfilerBarCoreTests` für die Aufteilung `NEEDS YOU` /
  `RUNNING` (leere Liste, keine wartende, gemischte Reihenfolge bleibt stabil).
- `pnpm macos:test` grün, `swift build` ohne Warnungen zu neuen Dateien.
- Screenshots neu erzeugen (`macos/scripts/screenshots.sh`), die
  Demo-Fixture enthält bereits eine wartende Session. Popover hell/dunkel und
  `detail-overview`/`detail-tools` ansehen.
- Von Hand in der laufenden App: Rückfrage erscheint aus Popover, Rechtsklick
  und Detailfenster; `Cancel` beendet nichts; Auto-Freigabe fragt nicht.

## Dem Builder überlassen

- Genaue Abstände, Schriftgrößen und Symbolwahl innerhalb der Skizzen, solange
  sie zum bestehenden Stil der App passen.
- Wo die Aufteilungsfunktion und der Rückfrage-Helfer im Code genau liegen.
