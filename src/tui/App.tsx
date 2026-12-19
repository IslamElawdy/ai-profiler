import { Box, Text, useApp, useInput } from "ink";
import { basename } from "node:path";
import { useCallback, useRef, useState } from "react";
import type { Profile } from "../artifact/profile.js";
import { getTabs, useNavStack, type Tab } from "./shell.js";
import { formatCount, formatModels, formatMs, formatUsd } from "./format.js";
import { InfoView } from "./InfoView.js";
import { useTerminalColumns } from "./layout.js";
import { ScreenInputProvider, useScreenInput, useScreenInputState } from "./keys.js";
import { bucketTotal } from "../metrics/tokens.js";
// Registers the "overview" tab as an import side effect (T13 step 1). T14/T15
// add their own tab files here (or wherever App.tsx imports from) so `getTabs()`
// sees them too — neither ever needs to edit this file's JSX.
import "./tabs/Overview.js";

interface TabHostProps {
  tab: Tab;
  profile: Profile;
  selectTab: (id: string) => void;
}

/**
 * The session summary above every tab, cut to two lines: what this was and
 * what it cost. Everything else the old five-line header carried — the full
 * session id and path, branch, start time, turns and requests, the long cost
 * and timing notes — is one `i` away in the info view. The menu bar app makes
 * the same split (SessionDetailView.swift's header and its ⓘ popover).
 */
function Header({ profile }: { profile: Profile }): React.JSX.Element {
  const { session, cost, timeline, tokens } = profile;
  const meta = [
    session.projectPath ? basename(session.projectPath) : "(unknown project)",
    formatMs(timeline.spanMs),
    `${formatCount(bucketTotal(tokens.totals))} tokens`,
    cost ? formatUsd(cost.totalCostUSD) : "cost —",
    formatModels(session.models),
  ].join(" · ");

  return (
    <Box flexDirection="column">
      <Text bold wrap="truncate-end">
        {session.title ?? session.sessionId}
      </Text>
      <Text dimColor wrap="truncate-end">
        {meta}
      </Text>
    </Box>
  );
}

const DERIVED_CAVEAT =
  "Tool time lumps together execution, approval waits, and idle gaps — these are derived, not exact. ";
const INSTALL_HOOKS =
  "Run `ai-profiler install-hooks` to split execution, approval, and idle time precisely on future sessions.";

export interface TimingNote {
  /** One line under the tab bar, Overview only. */
  short: string;
  /** The whole explanation, in the info view. */
  long: string;
  color: "yellow" | "cyan";
}

/**
 * A missing hook install outranks anything about this particular session: it
 * is the one thing the user can still act on, and it holds for every session
 * they profile next, so it is a yellow warning even when this session did get
 * measured. With hooks in place there is nothing left to do, so a session that
 * predates them is a cyan note and a measured one says nothing at all.
 */
export function timingNote(profile: Profile, hooksInstalled: boolean): TimingNote | null {
  if (profile.session.provider && profile.session.provider !== "claude") {
    return {
      short: "ℹ Timing comes from message timestamps; missing token counts show as 0",
      long: "Timing is derived from message timestamps. Missing token counts appear as zero.",
      color: "cyan",
    };
  }
  const derived = profile.timeline.precision === "derived";
  if (!hooksInstalled) {
    return derived
      ? {
          short: "⚠ Hooks not installed: tool time is derived · run ai-profiler install-hooks",
          long: DERIVED_CAVEAT + INSTALL_HOOKS,
          color: "yellow",
        }
      : {
          short: "⚠ Hooks no longer installed · run ai-profiler install-hooks for future sessions",
          long: "This session was measured with hooks, but they are no longer installed. " + INSTALL_HOOKS,
          color: "yellow",
        };
  }
  if (derived) {
    return {
      short: "ℹ Tool time is derived: this session predates your hook install",
      long:
        DERIVED_CAVEAT +
        "This session predates your hook install, so it can't be re-measured; sessions started from now on " +
        "will split execution, approval, and idle time precisely.",
      color: "cyan",
    };
  }
  return null;
}

/**
 * Remounted (via the `key` in App below) whenever the active tab changes, so
 * each tab gets a fresh nav stack — drilling back out on `Esc` only needs to
 * restore state within a tab, not across a tab switch.
 */
function TabHost({ tab, profile, selectTab }: TabHostProps): React.JSX.Element {
  const nav = useNavStack({ id: tab.id, render: tab.render });

  const { textEntry } = useScreenInputState();
  useScreenInput((_input, key) => {
    // Esc that ends a text entry must not also pop. This relies on order: this
    // handler is registered before any screen's, so it still sees the entry as
    // open when the screen's own handler is about to close it.
    if (key.escape && nav.canPop && textEntry.current === 0) {
      nav.pop();
    }
  });

  return nav.current.render({ profile, nav, selectTab });
}

export interface AppProps {
  profile: Profile;
  /** Whether ai-profiler's hooks are currently installed — determines which derived-timing caveat to show. */
  hooksInstalled?: boolean;
  /** Test hook: called alongside Ink's own `exit()` so quitting is observable without a real TTY. */
  onQuit?: () => void;
}

export function App({ profile, hooksInstalled = false, onQuit }: AppProps): React.JSX.Element {
  const [tabIndex, setTabIndex] = useState(0);
  const [infoOpen, setInfoOpen] = useState(false);
  const textEntry = useRef(0);
  const { exit } = useApp();
  const tabs = getTabs();
  const columns = useTerminalColumns();
  const fullTabBarWidth = tabs.reduce((width, t, i) => width + `${i + 1} ${t.title}`.length, 0) + 2 * (tabs.length - 1);
  const compactTabs = fullTabBarWidth > columns;
  const activeIndex = tabIndex % tabs.length;
  const activeTab = tabs[activeIndex] as Tab;
  const note = timingNote(profile, hooksInstalled);

  const quit = () => {
    exit();
    onQuit?.();
  };

  // `←→` always cycles tabs, at every depth. Screens that offer more than one
  // view of the same data — ToolDetail's recipe/command/calls, Model's
  // requests/rollups — switch those with `v` instead, so no drilled-in screen
  // ever fights this handler for the same keypress, and the tab strip stays
  // reachable from anywhere (the menu bar app's tab picker is always on
  // screen too). While the info view is open it is the only thing that
  // answers: the tab behind it keeps its place untouched.
  useInput((input, key) => {
    // A screen taking typed text (the Tools filter) gets every key, these too.
    if (textEntry.current > 0) return;
    if (infoOpen) {
      if (input === "i" || key.escape) setInfoOpen(false);
      else if (input === "q") quit();
      return;
    }
    const digit = Number.parseInt(input, 10);
    if (input === "i") {
      setInfoOpen(true);
    } else if (/^[1-9]$/.test(input) && digit <= tabs.length) {
      setTabIndex(digit - 1);
    } else if (key.leftArrow) {
      setTabIndex((i) => (i - 1 + tabs.length) % tabs.length);
    } else if (key.rightArrow) {
      setTabIndex((i) => (i + 1) % tabs.length);
    } else if (input === "q") {
      quit();
    }
  });

  const selectTab = useCallback(
    (id: string) => {
      const index = getTabs().findIndex((t) => t.id === id);
      if (index >= 0) setTabIndex(index);
    },
    [],
  );

  return (
    <Box flexDirection="column">
      <Header profile={profile} />
      <Box borderStyle="single" borderTop={false} borderLeft={false} borderRight={false} />
      {tabs.length > 1 ? (
        // One row whatever the width (FRAME_ROWS counts it as one): short of
        // room, the other tabs show only their digit, which is their key.
        <Text wrap="truncate-end">
          {tabs.map((t, i) => {
            const label = compactTabs && i !== activeIndex ? `${i + 1}` : `${i + 1} ${t.title}`;
            return (
              <Text key={t.id}>
                {i === activeIndex ? (
                  <Text bold underline color="cyan">
                    {label}
                  </Text>
                ) : (
                  <Text dimColor>{label}</Text>
                )}
                {i < tabs.length - 1 ? "  " : ""}
              </Text>
            );
          })}
        </Text>
      ) : null}
      {note && activeTab.id === "overview" && !infoOpen ? (
        <Text color={note.color} wrap="truncate-end">
          {note.short}
        </Text>
      ) : null}
      <Box marginTop={1} flexDirection="column">
        <ScreenInputProvider suspended={infoOpen} textEntry={textEntry}>
          <Box display={infoOpen ? "none" : "flex"} flexDirection="column">
            <TabHost key={activeTab.id} tab={activeTab} profile={profile} selectTab={selectTab} />
          </Box>
        </ScreenInputProvider>
        {infoOpen ? <InfoView profile={profile} timing={note?.long ?? null} /> : null}
      </Box>
    </Box>
  );
}
